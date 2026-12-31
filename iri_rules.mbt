///|
/// IRI 合法性（形态 A 片）：含 scheme 冒号且无空白（"baz z" 类拒之——#t0123）
fn is_valid_absolute_iri(value : String) -> Bool {
  // scheme 冒号须在非首位（":fish" 空 scheme 非绝对——#t0118 oracle：走 vocab 拼接）；
  // scheme 首字符须为 ALPHA（RFC 3986 scheme 文法，规范 IRI 正则同款——"_:dt"
  // 的 scheme "_" 非法 ⇒ 非绝对，#ter40 oracle：bnode 不得作 datatype）
  let mut i = 0
  let mut has_colon = false
  let mut scheme_initial_alpha = false
  for ch in value {
    if i == 0 {
      scheme_initial_alpha = ch is ('a'..<='z' | 'A'..<='Z')
    }
    if ch is ':' && i > 0 {
      has_colon = true
    }
    if ch is (' ' | '\t' | '\n' | '\r') {
      return false
    }
    i += 1
  }
  scheme_initial_alpha && has_colon
}

///|
/// 真关键字判定（REC 1.7 关键字表——keyword 形态 + 表成员；"@iri" 等
/// keyword 形态但非表成员者**不是**关键字）
fn is_keyword(value : String) -> Bool {
  value
  is ("@base"
  | "@container"
  | "@context"
  | "@direction"
  | "@graph"
  | "@id"
  | "@import"
  | "@included"
  | "@index"
  | "@json"
  | "@language"
  | "@list"
  | "@nest"
  | "@none"
  | "@prefix"
  | "@propagate"
  | "@protected"
  | "@reverse"
  | "@set"
  | "@type"
  | "@value"
  | "@version"
  | "@vocab")
}

///|
/// keyword 形态判定（戊批——REC 3.1："@" 后跟一个或多个纯 ALPHA；REC 关键字
/// 均为此形态。"@" 空尾 / 含 "." 等非 ALPHA = 非 keyword 形态，可作普通 term
/// ——#t0119 oracle：@/@foo.bar 可用、@ignoreMe（纯 ALPHA）被忽略）
fn has_keyword_form(value : String) -> Bool {
  match value.get_char(0) {
    Some('@') => {
      let mut seen_at = false
      let mut alpha_count = 0
      let mut all_alpha = true
      for ch in value {
        if !seen_at {
          seen_at = true
        } else if ch is ('a'..<='z' | 'A'..<='Z') {
          alpha_count += 1
        } else {
          all_alpha = false
          break
        }
      }
      all_alpha && alpha_count >= 1
    }
    _ => false
  }
}

///|
/// bnode 判定（_: 前缀）
fn is_bnode_label(value : String) -> Bool {
  match value.get_char(0) {
    Some('_') =>
      match value.get_char(1) {
        Some(':') => true
        _ => false
      }
    _ => false
  }
}

///|
/// 首个冒号的代码单元索引（compact 分段用；冒号为 BMP ⇒ 切片边界必合法）
fn colon_index(value : String) -> Int32? {
  let mut i = 0
  for ch in value {
    if ch is ':' {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// 冒号切分（平台中立：字符迭代拼装，避免 StringView 切片的抛错面差异）。
/// 语义：at 位为冒号本身——prefix = at 之前、suffix = at 之后（冒号丢弃）
fn split_first_colon(value : String, at : Int32) -> (String, String) {
  let pre = StringBuilder()
  let suf = StringBuilder()
  let mut i = 0
  for ch in value {
    if i < at {
      pre <+ "\{ch}"
    } else if i > at {
      suf <+ "\{ch}"
    }
    i += 1
  }
  (pre.to_string(), suf.to_string())
}

///|
/// authority 根截取（scheme://authority——绝对路径引用替换 path 时的保留段；
/// 平台中立字符迭代，避免切片抛错面差异）。无 scheme 冒号或 scheme 后非 "//"
/// → None（链式相对 base 无 authority 形态，落回相对合并）
fn authority_root(value : String) -> String? {
  let scheme_end = match colon_index(value) {
    Some(at) => at
    None => return None
  }
  if !(value.get_char(scheme_end + 1) is Some('/') &&
    value.get_char(scheme_end + 2) is Some('/')) {
    return None
  }
  // scheme:// 后逐字符累加至首个 "/"（authority 终点；无 → 至串尾）
  let root = StringBuilder()
  let mut i = 0
  for ch in value {
    if i > scheme_end + 2 && ch is '/' {
      break
    }
    root <+ "\{ch}"
    i += 1
  }
  Some(root.to_string())
}

///|
/// RFC 3986 5.2.3 merge：value 绝对路径引用（"/" 开头）→ authority 保留、
/// path 整体替换（#t0051 oracle：/issue/1 → https://w3c.github.io/issue/1）；
/// value 相对 → base 截最后 "/"（含）+ value；base 无 "/" → 补根 "/"
/// （#t0129/#t0130 oracle：/example + relative-iri → /example/relative-iri）
fn merge_base_reference(base : String, reference : String) -> String {
  if base is "" {
    return reference
  }
  // 空引用（RFC 3986 5.2：R.path 空且无 query/fragment ⇒ T = base 原样——
  // toRdf #t0016 oracle：@id "" 取文档全 URL 含文件名，不得坍缩到目录）
  if reference is "" {
    return base
  }
  // base 自身 fragment 剥除（RFC 3986 5.2：fragment 不参与 base 解析——
  // #t0029 oracle：base "file#with-a-fragment" + "#fragment-works" →
  // "file#fragment-works"）
  let base = match base.find("#") {
    Some(idx) => base[:idx].to_owned()
    None => base
  }
  // scheme 相对引用（"//" 开头 = 引用自带 authority——RFC 3986 5.2.3：
  // 保留 base scheme、authority 整体换新，#t0029 oracle）
  if reference.get_char(0) is Some('/') && reference.get_char(1) is Some('/') {
    match colon_index(base) {
      Some(at) => {
        let scheme = base[:at + 1].to_owned()
        return "\{scheme}\{reference}"
      }
      None => ()
    }
  }
  // 同文档 fragment 引用（#t0029 oracle：#fragment-works 锚定 base 全 URL，
  // 不动 path）；base 自带 fragment 场景套件内不出现
  if reference.get_char(0) is Some('#') {
    return "\{base}\{reference}"
  }
  // 查询引用（"?" 开头）：剥 base 自身 query 后拼接（RFC 3986 5.2.3）
  if reference.get_char(0) is Some('?') {
    match base.find("?") {
      Some(idx) => {
        let head = base[:idx].to_owned()
        return "\{head}\{reference}"
      }
      None => return "\{base}\{reference}"
    }
  }
  if reference.get_char(0) is Some('/') {
    match authority_root(base) {
      Some(root) => return "\{root}\{reference}"
      None => () // 无 authority 形态 → 落相对合并
    }
  }
  // 相对合并（RFC 5.2.3）：idx 落在 scheme 后 "//" 尾内（http://a 的 idx=6）
  // ⇒ base.path 空 ⇒ 补根 "/"；否则 idx = 目录段截位 ⇒ 截最后 "/"（含）+
  // 引用（目录替换——#t0131/#t0132 oracle：tag:example/foo + a →
  // tag:example/a）。authority 感知边界取代 idx>6 魔数（短 scheme 角：
  // a://b/c、ex:/a 曾误走补根臂——套件不可达，wbtest oracle 校验）
  match base.rev_find("/") {
    Some(idx) => {
      let authority_slash_end = match colon_index(base) {
        Some(at) =>
          if base.get_char(at + 1) is Some('/') &&
            base.get_char(at + 2) is Some('/') {
            at + 2
          } else {
            -1
          }
        None => -1
      }
      if idx <= authority_slash_end {
        "\{base}/\{reference}"
      } else {
        let head = base[:idx + 1].to_owned()
        "\{head}\{reference}"
      }
    }
    None =>
      // base 全串无 "/"（B组①——scheme-only 形："tag:example"/"ex:"）：
      // RFC 5.2.3 base.path 无目录段 ⇒ 引用替换整段路径、scheme 保留
      //（#t0130/#tli11 oracle：tag:example+a → tag:a、ex:+test → ex:test）
      match colon_index(base) {
        Some(at) => "\{base[:at + 1].to_owned()}\{reference}"
        None => "\{base}\{reference}"
      }
  }
}

///|
/// authority/path 切分（RFC 3986 5.2.4 点段消除只作用于 path——平台中立
/// 字符迭代拼装）。无 scheme://authority 形态 → ("", 全串)
fn split_authority_path(value : String) -> (String, String) {
  let scheme_end = match colon_index(value) {
    Some(at) => at
    None => return ("", value)
  }
  if !(value.get_char(scheme_end + 1) is Some('/') &&
    value.get_char(scheme_end + 2) is Some('/')) {
    return ("", value)
  }
  let authority = StringBuilder()
  let path = StringBuilder()
  let mut in_path = false
  let mut i = 0
  for ch in value {
    if i > scheme_end + 2 && ch is '/' {
      in_path = true
    }
    if in_path {
      path.write_string("\{ch}")
    } else {
      authority.write_string("\{ch}")
    }
    i += 1
  }
  (authority.to_string(), path.to_string())
}

///|
fn resolve_base_value(value : String, previous : String?) -> String {
  if is_valid_absolute_iri(value) {
    return value
  }
  let prev = match previous {
    Some(b) => b
    None => ""
  }
  // A组①（#t0122 s091 oracle vs #t0127 s296 反例族）：引用拆 = 路径部分
  // （首个 ?/# 之前）+ 尾巴（query/fragment 原样照挂）。**路径部分为空 ⇒
  // merge 原样、不进路径处理**（RFC 5.2：R.path 未定义时 T.path = Base.path
  // 词面——s091 base "/./" 保留）；非空 ⇒ 段算法跑 merge 后整条路径（s296
  // ".?a=b" → base 目录 + "?a=b"）。
  let mut cut = -1
  for i in 0..<value.length() {
    let ch = value.get_char(i)
    if ch == Some('?') || ch == Some('#') {
      cut = i
      break
    }
  }
  let ref_path = if cut >= 0 { value[:cut].to_owned() } else { value }
  let ref_suffix = if cut >= 0 { value[cut:].to_owned() } else { "" }
  if ref_path is "" {
    return merge_base_reference(prev, value)
  }
  let merged = merge_base_reference(prev, ref_path)
  let (authority, full_path) = split_authority_path(merged)
  if authority is "" {
    return merged
  }
  // A组②（RFC 3986 5.2.4——remove_dot_segments 作用于 **merge 后整条
  // path**，base 贡献段一并消除：#t0091 oracle，base "/./" 不保留；路径
  // 为空时才词面保留——上方 A① 早退）。段源 = full_path **去首段**（首段
  // 恒为根标记 ""，由 seeds=[""] 承担）：斜杠开形（"/x" / "//authority/x"）
  // merge 已换根，full_path 即引用自身路径（base 段不入）；相对形 full_path
  // = base 目录 + 引用（merge 只换尾段），点段规则均匀作用两方贡献段。
  // "//g" 合并后 full_path="" ⇒ 段空 ⇒ 渲染裸 authority（s006 oracle）。
  // 段规则："." 丢弃（**段尾 "." ⇒ 尾斜杠**，s117 "./g/." → "g/"）；".."
  // 弹一段（**守卫 >1 护根标记——超根截停**，#t0029 still-root oracle；
  // **段尾 ".." ⇒ 尾斜杠**）；**内部空段保真**（RFC 不折叠 "//"——#t0128
  // base "ab//de" oracle；s303 "../xyz" 弹掉的正是空段 → 单斜杠）；
  // **段尾空段 ⇒ 尾斜杠**。#t0122 s100：/bb/ccc/../../.. → "/"。
  let segs : Array[String] = [""]
  let raw = full_path.split("/").to_array()
  let tokens : Array[String] = []
  for j in 1..<raw.length() {
    tokens.push(raw[j].to_owned())
  }
  let n = tokens.length()
  let mut trailing = false
  for i in 0..<n {
    let seg = tokens[i]
    if seg is ".." {
      // 守卫 >1：segs[0] 是根标记（""），禁弹（规则①——超根截停）
      if segs.length() > 1 {
        let _ = segs.pop()
      }
      if i == n - 1 {
        trailing = true
      }
    } else if seg is "." {
      if i == n - 1 {
        trailing = true
      }
    } else if seg is "" {
      // 空段：内部 = 保真入栈（#t0128）；段尾 = 尾斜杠标记，不入栈
      if i == n - 1 {
        trailing = true
      } else {
        segs.push(seg)
      }
    } else {
      segs.push(seg)
    }
  }
  let out = StringBuilder()
  out.write_string(authority)
  for i, seg in segs {
    // i>0 条件 join：首段（根标记 ""）不产生斜杠——authority 自带 "//"
    if i > 0 {
      out.write_string("/")
    }
    out.write_string(seg)
  }
  if trailing {
    out.write_string("/")
  }
  out.write_string(ref_suffix)
  out.to_string()
}

///|
/// IRI 展开（②批分拣链 + ③批 vocab/vocab 位门控）：对齐 iri_rules 表序
/// （keyword → term[仅 vocab 位] → bnode → compact → absolute → vocab relative → relative）。
/// **#ter48 oracle**：@id 位 terms-are-not-considered（vocab=false ⇒ 不查表不拼 vocab）。
/// **边界行为**：term 未命中/前缀未声明 = 非错误落链；value 位无 vocab 无 base = 原样。
impl IriExpander for StandardExpander with fn expand_iri(
  _self,
  active : ActiveContext,
  value : String,
  document_relative : Bool,
  vocab : Bool,
) -> Result[String, JsonLdError] {
  // 1 keyword：keyword 形态（"@" 后纯 ALPHA ≥1）原样返回——**未知 keyword
  // 亦原样**（节点位由属性门/忽略语义处理，#t0119/#tpr34/#tpr36 oracle）；
  // "@" 空尾或含非 ALPHA（"." 等）= 非 keyword 形态，继续分拣（可命中 term
  // 定义——#t0119 oracle：@/@foo.bar term 可用）
  if has_keyword_form(value) {
    return Ok(value)
  }
  // 2 term 精确查表：仅 vocab 位
  if vocab {
    match active.terms.get(value) {
      Some(td) =>
        match td.iri {
          Some(iri) => return Ok(iri)
          None => ()
        }
      None => ()
    }
  }
  // 3 bnode：_: 前缀原样
  if is_bnode_label(value) {
    return Ok(value)
  }
  // 4 compact：prefix ∈ terms 且未被 @prefix:false 抑制（#tpr29 oracle）→
  // 定义 IRI + suffix；**suffix 以 "//" 开头 = 非 compact**（protocol-like
  // authority——#t0067 oracle：http:// 类键不被 term 前缀误吃）
  match colon_index(value) {
    Some(at) => {
      let (prefix, suffix) = split_first_colon(value, at)
      let double_slash = suffix.get_char(0) is Some('/') &&
        suffix.get_char(1) is Some('/')
      if !double_slash {
        match active.terms.get(prefix) {
          Some(td) =>
            if td.is_prefix is Some(false) {
              ()
            } else {
              match td.iri {
                Some(base_iri) => return Ok("\{base_iri}\{suffix}")
                None => ()
              }
            }
          None => ()
        }
      }
    }
    None => ()
  }
  // 5 absolute：scheme 冒号 + 无空白 → 原样
  if is_valid_absolute_iri(value) {
    return Ok(value)
  }
  // 6 vocab relative：无冒号 + vocab 位为真 → 拼接（③批解挂；
  // #ter48 oracle：@id 位 vocab=false ⇒ @vocab 不参与）
  let meaningful_colon = colon_index(value) is Some(at) && at > 0
  if !meaningful_colon && vocab {
    match active.vocab {
      Some(v) => return Ok("\{v}\{value}")
      None => ()
    }
  }
  // 7 relative（document_relative 门控——「vocab 位 base 门控批」）：
  // vocab 位键展开（docRel=false）→ 原样返回不落 base merge（#t0003 oracle：
  // 未映射 term 须被属性门丢弃，全局注入默认 base 亦不得改变键行为）；
  // document-relative 位（@id/@type 值、coercion 值——#t0051/#t0050/#t0056/
  // #t0057 oracle）→ 复用 resolve_base_value（raw 合并 + RFC 3986 5.2.4
  // 点段消除——#t0029 oracle：./ 与 ../ 相对解析消点段）；无 base → 原样
  if !document_relative {
    return Ok(value)
  }
  match active.base {
    Some(base) => Ok(resolve_base_value(value, Some(base)))
    None => Ok(value)
  }
}

///|
impl IriExpander for StandardExpander with fn handle_keyword(
  _self,
  value : String,
) -> Result[String, JsonLdError] {
  // 关键字原样通过（@xxx 不展开）
  Ok(value)
}

///|
/// compact 展开（②批）：prefix ∈ terms → 定义 IRI + suffix；
/// 未声明前缀 = 非错误拒绝（InvalidValue——落链语义由 expand_iri 负责）
impl IriExpander for StandardExpander with fn expand_compact(
  _self,
  active : ActiveContext,
  value : String,
  _document_relative : Bool,
  _vocab : Bool,
) -> Result[String, JsonLdError] {
  match colon_index(value) {
    Some(at) => {
      let (prefix, suffix) = split_first_colon(value, at)
      match active.terms.get(prefix) {
        Some(td) =>
          match td.iri {
            Some(base_iri) => Ok("\{base_iri}\{suffix}")
            None => Err(JsonLdError::InvalidValue("compact prefix without IRI"))
          }
        None => Err(JsonLdError::InvalidValue("compact prefix not declared"))
      }
    }
    None => Err(JsonLdError::InvalidValue("expand_compact: no colon"))
  }
}

///|
/// vocab 相对拼接（③批解挂）：@vocab 未声明 = Err 非静默拼接；命中 = vocab + value
impl IriExpander for StandardExpander with fn concat_vocab(
  _self,
  active : ActiveContext,
  value : String,
) -> Result[String, JsonLdError] {
  match active.vocab {
    Some(vocab) => Ok("\{vocab}\{value}")
    None => Err(JsonLdError::InvalidValue("@vocab not declared"))
  }
}

///|
/// base 相对解析：RFC 3986 5.2 相对引用解析（resolve_base_value，含点段消除等）
impl IriExpander for StandardExpander with fn resolve_base(
  _self,
  active : ActiveContext,
  value : String,
) -> Result[String, JsonLdError] {
  Ok(resolve_base_value(value, active.base))
}

///|
/// term 查表（②批）：s ∈ active.terms → 定义 IRI；未命中 = InvalidValue
/// （term 已由条件 term_defined 门控；落链语义由 expand_iri 负责——产品路径内联）
impl IriExpander for StandardExpander with fn lookup_term(
  _self,
  active : ActiveContext,
  value : String,
) -> Result[String, JsonLdError] {
  match active.terms.get(value) {
    Some(td) =>
      match td.iri {
        Some(iri) => Ok(iri)
        None => Err(JsonLdError::InvalidValue("term definition without IRI"))
      }
    None => Err(JsonLdError::InvalidValue("term not defined"))
  }
}
