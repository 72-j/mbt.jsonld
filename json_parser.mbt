///|
/// JSON 值（内部文档模型）
/// 实施卷规则（spec.md §7）：包装官方 core 解析器
/// （moonbitlang/core/json，工具链内置零依赖），不自建解析层。
/// Object 收有序对——core 按 Map 折叠后转出：重复键 last-wins（占首现位）、
/// 键序 ≈ 首现序（1.1 算法按属性排序 + 输出侧自排序）。
#derive(Eq, Debug)
pub(all) enum JsonValue {
  Null
  Bool(Bool)
  Number(Double)
  String(String)
  Array(Array[JsonValue])
  /// 对象：有序对数组而非 Map——模型面保「键 → 值」成对形状（core 侧折叠语义见上）
  Object(Array[(String, JsonValue)])
}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格为常规方法（2026-09-25）
pub extend JsonValue with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Eq 派生的 equal/not_equal 显式升格（2026-09-25，比对结构相等用）
pub extend JsonValue with Eq::{equal, not_equal}

///|
/// JSON 解析接口：官方解析器包装。
/// 数模型边界：`JsonValue::Number` 承载 IEEE 754 有限 double；解析边界拒绝
/// 非有限数（NaN/±Inf，如 `1e9999`），保证 `parse_json → render_json` 恒产
/// 合法 JSON。超过 double 精确域的数词形/原始 repr 不保留（按 double 值处理）。
pub fn parse_json(text : String) -> Result[JsonValue, JsonLdError] {
  let parsed = try @json.parse(text) catch {
    err => return Err(JsonLdError::Syntax("JSON parse error: \{err}"))
  } noraise {
    v => v
  }
  let value = json_to_value(parsed)
  // 非有限数门（RFC 8259 / RFC 8785）：core JSON 对数溢出饱和成
  // Infinity（如 1e9999）；JsonValue::Number 只承载 IEEE 754 有限值，
  // 拒绝发生在此解析边界，保证 parse_json → render_json 恒产合法 JSON。
  match non_finite_message(value) {
    Some(msg) =>
      Err(
        JsonLdError::InvalidValue(
          "non-finite number (\{msg}) is not representable in JSON",
        ),
      )
    None => Ok(value)
  }
}

///|
/// 递归检查非有限数（NaN / ±Infinity）；命中返回词面，否则 None。
fn non_finite_message(value : JsonValue) -> String? {
  match value {
    JsonValue::Number(n) =>
      if n != n {
        Some("NaN")
      } else if n == 1.0 / 0.0 {
        Some("Infinity")
      } else if n == -1.0 / 0.0 {
        Some("-Infinity")
      } else {
        None
      }
    JsonValue::Array(items) => {
      for item in items {
        match non_finite_message(item) {
          Some(msg) => return Some(msg)
          None => ()
        }
      }
      None
    }
    JsonValue::Object(pairs) => {
      for pair in pairs {
        match non_finite_message(pair.1) {
          Some(msg) => return Some(msg)
          None => ()
        }
      }
      None
    }
    _ => None
  }
}

///|
/// core Json → JsonValue 绑定
fn json_to_value(value : Json) -> JsonValue {
  match value {
    Json::Null => JsonValue::Null
    Json::True => JsonValue::Bool(true)
    Json::False => JsonValue::Bool(false)
    Json::Number(n, ..) => JsonValue::Number(n)
    Json::String(s) => JsonValue::String(s)
    Json::Array(items) => JsonValue::Array(items.map(json_to_value))
    Json::Object(fields) => {
      let pairs : Array[(String, JsonValue)] = []
      for name, item in fields {
        pairs.push((name, json_to_value(item)))
      }
      JsonValue::Object(pairs)
    }
  }
}
