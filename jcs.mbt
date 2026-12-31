///|
/// JCS（RFC 8785）规范化 JSON 序列化：键 UTF-16 码元序 / 转义 / 数值词形

///|
/// 十六进制位（JCS 转义 <0x20 用——入参受控 0..15）
fn nq_hex_char(d : Int32) -> Char {
  (if d < 10 { '0'.to_int() + d } else { 'a'.to_int() + d - 10 })
  .to_char()
  .unwrap()
}

///|
/// JCS 字符串转义（RFC 8785 §3.2.2.2）：短转义 \" \\ \b \t \n \f \r +
/// 其余 <0x20 用 \u00xx 小写十六进制；余字面 UTF-8 直通。
fn nq_jcs_escape(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\u{8}' => out.write_string("\\b")
      '\t' => out.write_string("\\t")
      '\n' => out.write_string("\\n")
      '\u{c}' => out.write_string("\\f")
      '\r' => out.write_string("\\r")
      _ =>
        if ch.to_int() < 0x20 {
          let v = ch.to_int()
          out.write_string("\\u00")
          out.write_char(nq_hex_char(v / 16))
          out.write_char(nq_hex_char(v % 16))
        } else {
          out.write_char(ch)
        }
    }
  }
  out.to_string()
}

///|
/// JCS 数组（逗号连接，无空格）
fn nq_jcs_array(items : Array[JsonValue]) -> String raise JcsError {
  let parts = StringBuilder()
  parts.write_string("[")
  for i, item in items {
    if i > 0 {
      parts.write_string(",")
    }
    parts.write_string(nq_jcs(item))
  }
  parts.write_string("]")
  parts.to_string()
}

///|
/// JCS 键序比较器（RFC 8785 §3.2.3：UTF-16 码元序——与 ECMAScript
/// Array.sort 同律）。非 BMP 键以代理对首码元（0xD800..0xDBFF）参与排序，
/// 故 U+E000..U+FFFF 段（含 PUA）反居非 BMP 之前；码点序会将其倒置
/// （RFC 8785 例：U+1F600 < U+FB33，码点序则反）。
/// String::compare = 长度优先假序，不可用（tjs09 实证 sin/peach 逆序）。
fn nq_key_compare(a : String, b : String) -> Int32 {
  let na = a.length()
  let nb = b.length()
  let n = if na < nb { na } else { nb }
  for i in 0..<n {
    let va = a[i].to_int()
    let vb = b[i].to_int()
    if va != vb {
      return va - vb
    }
  }
  na - nb
}

///|
/// JCS 对象（键序 = nq_key_compare——UTF-16 码元序）
fn nq_jcs_object(pairs : Array[(String, JsonValue)]) -> String raise JcsError {
  let sorted = pairs.map(fn(pair) { (pair.0, pair.1) })
  sorted.sort_by(fn(a, b) { nq_key_compare(a.0, b.0) })
  let parts = StringBuilder()
  parts.write_string("{")
  for i, pair in sorted {
    if i > 0 {
      parts.write_string(",")
    }
    parts.write_string("\"")
    parts.write_string(nq_jcs_escape(pair.0))
    parts.write_string("\":")
    parts.write_string(nq_jcs(pair.1))
  }
  parts.write_string("}")
  parts.to_string()
}

///|
/// JCS 序列化错误（RFC 8785 §3.2.2.3：非有限数——NaN/±Inf——不可表示，
/// 序列化面拒绝不产词形；诚实失败门）
pub(all) suberror JcsError {
  NonFinite(String)
}

///|
/// JCS 错误文案
pub fn JcsError::message(self : JcsError) -> String {
  match self {
    NonFinite(msg) => "non-finite number: \{msg}"
  }
}

///|
impl Show for JcsError with fn output(self, logger) -> Unit {
  logger.write_string(self.message())
}

///|
pub extend JcsError with Show::{output, to_string}

///|
/// JCS 规范序列化（RFC 8785；J3.3——#tjs01~23 oracle）：数值词形 =
/// ECMAScript Number::toString——MoonBit Double 显示即该形（探针实证：
/// "1e+30"/"0.002"/"1e-7"/负零 → "0"）。非有限数（NaN/±Inf）不可表示
/// ——拒绝（JcsError::NonFinite），不产 "Infinity" 非法词形。
fn nq_jcs(value : JsonValue) -> String raise JcsError {
  match value {
    JsonValue::Null => "null"
    JsonValue::Bool(b) => if b { "true" } else { "false" }
    JsonValue::Number(nv) => {
      if nv.is_nan() || nv.is_inf() {
        raise JcsError::NonFinite("\{nv}")
      }
      "\{nv}"
    }
    JsonValue::String(sv) => "\"" + nq_jcs_escape(sv) + "\""
    JsonValue::Array(items) => nq_jcs_array(items)
    JsonValue::Object(pairs) => nq_jcs_object(pairs)
  }
}

///|
/// JCS 规范化序列化出口（RFC 8785；评审处置后晋 pub）：键 = UTF-16
/// 码元序（nq_key_compare，§3.2.3）、字符串转义 §3.2.2.2、数值词形 =
/// ECMAScript Number::toString（J3.3，#tjs01~23 oracle 全绿）；非有限数
/// （NaN/±Inf，如 1e9999 输入）拒绝 raise JcsError::NonFinite（§3.2.2.3
/// ——不产 "Infinity" 非法词形）。与 json_canonical（比对归一器，比对
/// 用）分账：对外规范化序列化用本品。
pub fn jcs_serialize(value : JsonValue) -> String raise JcsError {
  nq_jcs(value)
}
