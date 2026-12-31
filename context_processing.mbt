///|
/// propagate=false 时的 previous context 置位（REC 4.1.2 步 3）：result 尚无
/// previous 才置为传入的 active（"已有 previous 不覆盖"——外层非传播 context 的
/// 快照优先保留）；propagate=true = 不置位。快照共享 active.terms 引用（本引擎
/// 的 context 构造一律先复制 terms 再改，输入 map 视为不可变）
fn previous_after(active : ActiveContext, propagate : Bool) -> PreviousContext? {
  match active.previous {
    Some(previous) => Some(previous)
    None =>
      if propagate {
        None
      } else {
        Some(PreviousContext::{
          base: active.base,
          vocab: active.vocab,
          terms: active.terms,
        })
      }
  }
}

///|
/// 回退到 previous context（REC 5.1.2 映射分支："set active context to previous
/// context from active context"）——无 previous = 原样返回（顶层/传播位）
fn StandardExpander::revert_previous(active : ActiveContext) -> ActiveContext {
  match active.previous {
    Some(previous) =>
      ActiveContext::{
        base: previous.base,
        vocab: previous.vocab,
        terms: previous.terms,
        previous: None,
        default_language: None,
        default_direction: None,
        compact_by_iri: None,
        compact_reverse: None,
        compact_prefixes: None,
      }
    None => active
  }
}

///|
/// 取元素级 `@context` 值（REC 5.1.2 "If element contains the entry @context"）。
/// 只认字面 `@context` 键：关键字别名 @context 被规范禁止（invalid keyword alias）
fn element_context_value(pairs : Array[(String, JsonValue)]) -> JsonValue? {
  for pair in pairs {
    if pair.0 is "@context" {
      return Some(pair.1)
    }
  }
  None
}

///|
/// 键是否展开为指定关键字·**快路**（常数因子优化：形状判定/嗅探/type-scoped 扫描
/// 原先对每个键跑一次完整 IRI 展开——热路径上按"每键一次展开"付学费）。
/// 快路 = 字面命中 或 该键的 term 定义 IRI 就是该关键字；**保守回退**：仅当
/// vocab 含 `@`（病态：vocab 拼接理论上能造出 `"@xxx"`，无 oracle）时才走完整展开。
/// compact 形不可能命中关键字（前缀 IRI 是绝对 IRI，拼接结果不以 `@` 起）⇒ 不必展开。
fn StandardExpander::key_expands_to_keyword(
  self : StandardExpander,
  active : ActiveContext,
  key : String,
  keyword : String,
) -> Bool {
  if key == keyword {
    return true
  }
  match active.terms.get(key) {
    Some(term_definition) =>
      match term_definition.iri {
        Some(iri) => if iri == keyword { return true }
        None => ()
      }
    None => ()
  }
  match active.vocab {
    Some(vocab) =>
      if vocab.contains("@") {
        return match IriExpander::expand_iri(self, active, key, false, true) {
          Ok(expanded) => expanded == keyword
          Err(_) => false
        }
      }
    None => ()
  }
  false
}

///|
/// 值对象/单 @id 形判定（REC 5.1.2 回退门）：映射含任一键展开为 @value，或恰为
/// 单条展开为 @id。两者皆以**回退前** context 判定：
/// #tc015 oracle（单 @id 形不回退，type-scoped @base 仍作用）；
/// #tc020 oracle（值对象形不回退，type-scoped 的 `value:@value` 别名生效）
fn StandardExpander::is_value_or_id_shaped(
  self : StandardExpander,
  active : ActiveContext,
  element : JsonValue,
) -> Bool {
  match element {
    JsonValue::Object(pairs) => {
      for pair in pairs {
        if StandardExpander::key_expands_to_keyword(
            self,
            active,
            pair.0,
            "@value",
          ) {
          return true
        }
      }
      if pairs.length() == 1 &&
        StandardExpander::key_expands_to_keyword(
          self,
          active,
          pairs[0].0,
          "@id",
        ) {
        return true
      }
      false
    }
    _ => false
  }
}

///|
/// type-scoped context 应用（REC 5.1.2 "For each key … where key IRI expands to
/// @type"）：快照 = 传入 active（**元素级 @context 之后**）；@type 键按字典序、
/// 值数组项按字典序逐个套用其 td 的 local context（**propagate=false**，置
/// previous context 供新节点回退）；后套者叠加于前者。
/// oracle：#tc011/#tc017/#tc018（@type 数组序 ≠ 应用序，字典序定胜负）、
/// #tc008（@type 别名 term 亦触发）、#tc014（`[null]` 空化）、#tc026（@propagate
/// true 覆盖默认 false）。非串项跳过（REC "if term is a string"）
fn StandardExpander::apply_type_scoped_contexts(
  self : StandardExpander,
  active : ActiveContext,
  pairs : Array[(String, JsonValue)],
  options : JsonLdOptions,
) -> Result[ActiveContext, JsonLdError] {
  let type_keys : Array[String] = []
  for pair in pairs {
    if StandardExpander::key_expands_to_keyword(self, active, pair.0, "@type") {
      type_keys.push(pair.0)
    }
  }
  type_keys.sort_by(fn(a, b) { a.compare(b) })
  let mut current = active
  for key in type_keys {
    let terms : Array[String] = []
    for pair in pairs {
      if pair.0 == key {
        match pair.1 {
          JsonValue::Array(items) =>
            for item in items {
              match item {
                JsonValue::String(term) => terms.push(term)
                _ => ()
              }
            }
          JsonValue::String(term) => terms.push(term)
          _ => ()
        }
      }
    }
    terms.sort_by(fn(a, b) { a.compare(b) })
    for term in terms {
      // td 查询用快照，应用累积到 current（REC 原文；#tc018 oracle）
      match active.terms.get(term) {
        Some(term_definition) =>
          match term_definition.local_context {
            Some(local_context) =>
              match
                ContextProcessor::process_context(
                  self,
                  current,
                  local_context,
                  ContextFlags::type_scoped().with_context_base_url(
                    term_definition.context_base_url,
                  ),
                  options,
                ) {
                Ok(next) => current = next
                Err(e) => return Err(e)
              }
            None => ()
          }
        None => ()
      }
    }
  }
  Ok(current)
}

///|
/// 属性作用域 context 应用（scoped-context 批——REC 5.1.2 "property-scoped
/// context"）：active property 的 term 定义带 local context 时，其**值**展开前
/// 先做 Context Processing 并套用；无 local context / 无 term 定义 = 原样返回。
/// 两阶段语义（REC 4.2.2 注记）：定义期只校验（结果丢弃，错误 → invalid
/// scoped context），展开期才真正再处理应用（#tc037/#tc038/#tin06 oracle）
fn StandardExpander::apply_property_scoped_context(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  options : JsonLdOptions,
) -> Result[ActiveContext, JsonLdError] {
  match active.terms.get(term) {
    Some(term_definition) =>
      match term_definition.local_context {
        Some(local_context) =>
          ContextProcessor::process_context(
            self,
            active,
            local_context,
            ContextFlags::property_scoped().with_context_base_url(
              term_definition.context_base_url,
            ),
            options,
          )
        None => Ok(active)
      }
    None => Ok(active)
  }
}

///|
/// 属性值展开的 context 组装（REC 5.1.2 映射分支次序）：
/// ① property-scoped context 取自**传入 active（回退前）**——形判定与 scoped
///    定义都以 pre-revert context 为准（#tc012/#tc020 oracle）；
/// ② 回退：active.previous 存在且值既非值对象形也非单 @id 形 ⇒ 回退到 previous
///    （"term-scoped context 不跨新节点"：#tc009/#tc015/#tc016/#tc017 oracle）；
/// ③ 在（可能已回退的）context 上处理 property-scoped context。
/// 标量值不走本函数（标量分支不回退，只套 property-scoped——#tc007 oracle）
fn StandardExpander::property_value_context(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  value : JsonValue,
  options : JsonLdOptions,
) -> Result[ActiveContext, JsonLdError] {
  // ① 捕获 property-scoped context（回退**前** context 的 td——#tc012 oracle：
  //    type-scoped 里定义的 bar 自带 scoped context，回退会丢掉该定义，故先取）
  let property_scoped : TermDefinition? = match active.terms.get(term) {
    Some(term_definition) => Some(term_definition)
    None => None
  }
  // ② 回退门
  let base = match active.previous {
    Some(_) =>
      if StandardExpander::is_value_or_id_shaped(self, active, value) {
        active
      } else {
        StandardExpander::revert_previous(active)
      }
    None => active
  }
  // ③ 在（可能已回退的）context 上**直接应用捕获的** scoped context
  match property_scoped {
    Some(term_definition) =>
      match term_definition.local_context {
        Some(local_context) =>
          ContextProcessor::process_context(
            self,
            base,
            local_context,
            ContextFlags::property_scoped().with_context_base_url(
              term_definition.context_base_url,
            ),
            options,
          )
        None => Ok(base)
      }
    None => Ok(base)
  }
}

///|
/// 定义期 base URL 快照（庚批——#tc031 oracle）：term 所在 context 的装载
/// base URL——flags.base_url（装载链内）优先，缺省回落 documentUrl。
fn definition_base_url(
  flags : ContextFlags,
  options : JsonLdOptions,
) -> String? {
  match flags.base_url {
    Some(url) => Some(url)
    None => options.base
  }
}

///|
/// 应用面 base URL 覆写（庚批——#tc031 oracle）：td 携带的 scoped context 在
/// 应用期以其**定义期 base URL** 作 flags.base_url——远程 context 内定义的
/// scoping 引用锚定源 context 装载位（新建面 base_url=None 会回落 documentUrl，
/// 即 #tc031 的报错路径）。
fn ContextFlags::with_context_base_url(
  self : ContextFlags,
  context_base_url : String?,
) -> ContextFlags {
  { ..self, base_url: context_base_url, }
}

///|
/// context 引用解析共用件（REC 4.1.2 步 5.2.1——远程 String 臂与 @import 预处理
/// 共用）：引用对**context 装载 base URL** 合并。base 取 flags.base_url（装载链
/// 内 = context 自身 URL），缺省回落 options.base（documentUrl）——**不回落
/// active.base**：引用解析是算法输入位，不随 active @base 覆写走（#tc031
/// oracle：数组 context 首项 `@base` 覆写后，次项引用仍锚定文档位置；REC：
/// base URL "is often not the same as base or the base IRI of the active
/// context"）。
fn resolve_context_reference(
  context_ref : String,
  flags : ContextFlags,
  options : JsonLdOptions,
) -> Result[String, JsonLdError] {
  match flags.base_url {
    Some(url) => Ok(merge_base_reference(url, context_ref))
    None =>
      match options.base {
        Some(url) => Ok(merge_base_reference(url, context_ref))
        None =>
          Err(
            JsonLdError::InvalidContext(
              "loading remote context failed: no base URL to resolve \{context_ref}",
            ),
          )
      }
  }
}

///|
/// 远程 context 装载共用件（REC 4.1.2 步 5.2.5 / 步 5.4 共用）：loader 装载 →
/// JSON 解析 → 解包顶层 @context 成员。装载失败 → loading remote context
/// failed；非对象或无该成员 → invalid remote context。返回解包后的内联 context
/// （调用面不再判 None——共用件已保证形态）。
fn load_context_document(
  resolved : String,
  options : JsonLdOptions,
) -> Result[JsonValue, JsonLdError] {
  let loader = match options.load_context {
    Some(loader) => loader
    None => return Err(JsonLdError::Unsupported("context loader not provided"))
  }
  let text = match loader(resolved) {
    Ok(text) => text
    Err(msg) =>
      return Err(
        JsonLdError::InvalidContext("loading remote context failed: \{msg}"),
      )
  }
  let loaded = match parse_json(text) {
    Ok(value) => value
    Err(_e) =>
      return Err(
        JsonLdError::InvalidContext(
          "loading remote context failed: invalid JSON at \{resolved}",
        ),
      )
  }
  // 装载结果须含 @context 成员（步 5.2.5）：非对象或无该成员 → invalid remote context
  let inner : JsonValue? = match loaded {
    JsonValue::Object(pairs) => {
      let mut found : JsonValue? = None
      for pair in pairs {
        if pair.0 is "@context" {
          found = if found is None { Some(pair.1) } else { found }
        }
      }
      found
    }
    _ => None
  }
  match inner {
    Some(inner_value) => Ok(inner_value)
    None =>
      Err(JsonLdError::InvalidContext("invalid remote context: \{resolved}"))
  }
}

///|
/// @import 条目合并件（REC 4.1.2 步 5.4；庚批——#tso05/06/08/09/11 oracle）：
/// 装载 imported context 并做形态/链式校验，与本 context 条目**条目级合并**：
/// 「merging context into import context, **replacing common entries**」——
/// imported 条目在前、同名条目以本 context 侧**替换**（不并存；#tso11 oracle：
/// imported 的 term 定义不参与处理，故不受本 context `@protected` 追溯保护）、
/// @import 条目剥离（合并后主循环不再见）。校验：1.0 模式 →
/// invalid context entry；值非串 → invalid @import value；imported 文档须为
/// context 定义 **map**（数组/标量 → invalid remote context）；imported 自身含
/// @import → invalid context entry（链式装载禁——REC 步 5.4）。
fn merge_import_entries(
  import_value : JsonValue,
  local_pairs : Array[(String, JsonValue)],
  flags : ContextFlags,
  options : JsonLdOptions,
) -> Result[Array[(String, JsonValue)], JsonLdError] {
  if options.processing_mode is JsonLd10 {
    return Err(JsonLdError::InvalidContext("invalid context entry"))
  }
  let import_ref = match import_value {
    JsonValue::String(context_ref) => context_ref
    _ => return Err(JsonLdError::InvalidContext("invalid @import value"))
  }
  let resolved = match resolve_context_reference(import_ref, flags, options) {
    Ok(url) => url
    Err(e) => return Err(e)
  }
  let imported = match load_context_document(resolved, options) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let imported_pairs = match imported {
    JsonValue::Object(pairs) => pairs
    _ =>
      return Err(
        JsonLdError::InvalidContext("invalid remote context: \{resolved}"),
      )
  }
  for imported_pair in imported_pairs {
    if imported_pair.0 is "@import" {
      return Err(JsonLdError::InvalidContext("invalid context entry"))
    }
  }
  // 本 context 键集（去 @import 后）——imported 侧同名条目被替换剔除
  let local_keys : Map[String, Bool] = Map([])
  for pair in local_pairs {
    if !(pair.0 is "@import") {
      local_keys[pair.0] = true
    }
  }
  let merged : Array[(String, JsonValue)] = []
  for imported_pair in imported_pairs {
    if !local_keys.contains(imported_pair.0) {
      merged.push(imported_pair)
    }
  }
  for pair in local_pairs {
    if !(pair.0 is "@import") {
      merged.push(pair)
    }
  }
  Ok(merged)
}

///|
/// ContextProcessor 实现（③批）：@context 声明 → ActiveContext 构建/继承（简单形态）。
/// 继承：terms/vocab/base 父副本（ADR-JL-4 不可变语义 = 副本）；数组 context = 逐项合并。
/// 实现范围：term→IRI 字符串定义、@vocab（相对先经 base）、@base、term=null（移除）。
/// 未落（红而非错）：term 定义对象形态（@type/@container——⑤批）、@language/@direction
/// 默认（后由丙批落）。
/// **己批**：远程 context String 臂（REC 4.1.2 步 5.2：resolve → skip → overflow
/// → load → recurse；装载链终止两机制）。
/// **庚批**：@import 预处理（步 5.4：装载 + 条目级合并 + 链式禁）+ 引用解析
/// base 锚定 context 装载位（resolve_context_reference——不随 active @base 覆写）。
/// **type-scoped 批**：`propagate` 参数（调用方默认；local context 的 @propagate
/// 成员优先）——propagate=false 时置 previous context，供新节点对象回退
/// （REC 4.1.2 步 3）。
/// **@protected 批**：上下文级 `@protected` 成员为 td 默认保护位；`override
/// protected` 由调用面旗标传入（property-scoped/定义期校验 = true，type-scoped/
/// 元素级 = false）；`null` 空化遇保护 term 且 override=false → invalid context
/// nullification。
impl ContextProcessor for StandardExpander with fn process_context(
  _self,
  active : ActiveContext,
  local_context : JsonValue,
  flags : ContextFlags,
  options : JsonLdOptions,
) -> Result[ActiveContext, JsonLdError] {
  let mut vocab = active.vocab
  let mut base = active.base
  match local_context {
    // context nullification（REC 4.1.2：数组项为 null = 重置为新初始 context，
    // **base IRI 取原 base URL**）——scoped-context 判例：#tc014（type-scoped
    // `[null]`）/ #tc018（`[null, {...}]`）的 scoped context 形态若不接受，定义期
    // 校验会误判 invalid scoped context。**@protected 批门**：override protected
    // = false 且 active context 含任何保护 term → invalid context nullification
    // （#pr05/#pr17/#pr18/#pr20/#pr21 oracle）
    JsonValue::Null => {
      if !flags.override_protected && has_protected_term(active) {
        return Err(JsonLdError::InvalidContext("invalid context nullification"))
      }
      // nullification 保 base URL；propagate=false 时把 previous 带过新 result
      // （REC 4.1.2 步 5.2.1："if propagate is false, previous context in result
      // to the previous value of result"）
      Ok(ActiveContext::{
        base: initial_context(options).base,
        vocab: None,
        terms: Map([]),
        previous: previous_after(active, flags.propagate),
        default_language: None,
        default_direction: None,
        compact_by_iri: None,
        compact_reverse: None,
        compact_prefixes: None,
      })
    }
    JsonValue::String(context_ref) =>
      StandardExpander::process_remote_context(
        _self, active, context_ref, flags, options,
      )
    JsonValue::Array(items) => {
      // 数组 context：逐项合并（前项产出为后项输入）
      let mut current = active
      for item in items {
        match
          ContextProcessor::process_context(
            _self, current, item, flags, options,
          ) {
          Ok(next) => current = next
          Err(e) => return Err(e)
        }
      }
      Ok(current)
    }
    JsonValue::Object(pairs) => {
      // @import 预处理（REC 4.1.2 步 5.4；庚批）：见 merge_import_entries——
      // 有 @import 条目时以合并对列（imported 在前、本 context 去 @import）作
      // 工作对列；无则原对列直通。合并后主循环不再见 @import 键。
      let mut import_found : JsonValue? = None
      for pair in pairs {
        if pair.0 is "@import" && import_found is None {
          import_found = Some(pair.1)
        }
      }
      let pairs = match import_found {
        None => pairs
        Some(import_value) =>
          match merge_import_entries(import_value, pairs, flags, options) {
            Ok(merged) => merged
            Err(e) => return Err(e)
          }
      }
      let keyword_owner : Map[String, String] = Map([])
      // 对象形态 term 定义缓冲（两遍处理——第二遍见主循环后）
      let deferred_td : Array[(String, Array[(String, JsonValue)])] = []
      // 继承：父 terms 复制——**仅当本 context 有 term 条目时才复制**（只含 context
      // 关键字时 terms 不可能被写，直接共享父 map，省 O(T) 复制；@vocab/@base 等
      // 关键字集合见下）
      let mut has_term_entries = false
      for pair in pairs {
        match pair.0 {
          "@base"
          | "@direction"
          | "@import"
          | "@language"
          | "@propagate"
          | "@protected"
          | "@version"
          | "@vocab" => ()
          _ => has_term_entries = true
        }
      }
      let new_terms : Map[String, TermDefinition] = if has_term_entries {
        let copied : Map[String, TermDefinition] = Map([])
        for k, td in active.terms {
          copied[k] = td
        }
        copied
      } else {
        active.terms
      }
      // @propagate 成员（REC 4.1.2 步 2；校验在步 5.x）：1.0 模式非法
      // （invalid context entry）；非布尔 → invalid @propagate value
      let mut propagate = flags.propagate
      // @protected 成员（REC 4.1.2 步 5 调用句：作为本 context 内 td 的**默认**
      // 保护位）：1.0 模式非法（先验，与 @propagate 同门）；非布尔 → invalid
      // @protected value
      let mut protected_default = false
      // 默认语言/方向（丙批——@language/@direction 臂）。起手 = **继承 active**
      //（REC 4.1.2 步 2 "Initialize result to the result of cloning active
      // context"——与上方 vocab/base 同克隆语义；缺键保持、显式 null 清除、
      // 串覆盖三态见主循环两臂）——旧起手 None 丢继承：scoped/嵌套 context
      // 未声明 @language/@direction 时外层默认被吞（#tdi13 首揭：en+rtl 不入
      // publisher 值内嵌字面量；推进役 2026-12-05）
      let mut default_language : String? = active.default_language
      let mut default_direction : String? = active.default_direction
      for pair in pairs {
        if pair.0 is "@propagate" {
          if options.processing_mode is JsonLd10 {
            return Err(JsonLdError::InvalidContext("invalid context entry"))
          }
          match pair.1 {
            JsonValue::Bool(flag) => propagate = flag
            _ =>
              return Err(
                JsonLdError::InvalidContext("invalid @propagate value"),
              )
          }
        }
        if pair.0 is "@protected" {
          if options.processing_mode is JsonLd10 {
            return Err(JsonLdError::InvalidContext("invalid context entry"))
          }
          match pair.1 {
            JsonValue::Bool(flag) => protected_default = flag
            _ =>
              return Err(
                JsonLdError::InvalidContext("invalid @protected value"),
              )
          }
        }
      }
      for pair in pairs {
        match pair.0 {
          "@vocab" =>
            match pair.1 {
              JsonValue::String(v) => {
                // 套件 oracle（#t0092[1.1] vs #t0115/#t0116[1.0]）：
                // 1.0 模式 = @vocab 非绝对（含相对/空串）即 invalid——对原始值判，
                // base 不补救；1.1 模式 = 对 base raw 拼接（#t0092：空串 → base
                // 本身、`../` 原样不消点段）
                // 1.0 校验（#t0115/#t0116 oracle：相对/空串非法）显式放行 bnode
                // 标签（#t0075 oracle：@vocab "_:" 合法——处理模式依赖第一实证
                // 的边界细化）；bnode 不落 base 拼接
                if options.processing_mode is JsonLd10 &&
                  !(is_valid_absolute_iri(v) || is_bnode_label(v)) {
                  return Err(
                    JsonLdError::InvalidContext("invalid vocab mapping"),
                  )
                }
                // 动态形态解析（@vocab 动态形态批——#t0124/#t0125 oracle）：
                // ① term 精确命中 ② compact（prefix ∈ in-progress terms，
                // suffix 非 "//"）③ 未命中回落既有 absolute/bnode/base-join
                //（t0092 语义不变：空串 → base 本身）
                let mut resolved_v : String? = None
                match new_terms.get(v) {
                  Some(td) =>
                    match td.iri {
                      Some(iri) => resolved_v = Some(iri)
                      None => ()
                    }
                  None => ()
                }
                if resolved_v is None {
                  match colon_index(v) {
                    Some(at) => {
                      let (prefix, suffix) = split_first_colon(v, at)
                      let double_slash = suffix.get_char(0) is Some('/') &&
                        suffix.get_char(1) is Some('/')
                      if !double_slash {
                        match new_terms.get(prefix) {
                          Some(td) =>
                            match td.iri {
                              Some(base_iri) =>
                                resolved_v = Some("\{base_iri}\{suffix}")
                              None => ()
                            }
                          None => ()
                        }
                      }
                    }
                    None => ()
                  }
                }
                let resolved = match resolved_v {
                  Some(r) => r
                  None =>
                    if is_valid_absolute_iri(v) || is_bnode_label(v) {
                      v
                    } else {
                      match vocab {
                        // 相对 @vocab 值 → 拼接现有 vocab（#t0111/#t0112
                        // oracle："./rel2#" 拼在 ctx1 vocab 之后）
                        Some(prev) => "\{prev}\{v}"
                        // 无现有 vocab 且有 base → RFC merge（"/x" 前导斜杠 =
                        // authority 路径替换——#t0110 oracle）
                        None =>
                          match base {
                            Some(b) => merge_base_reference(b, v)
                            None => v
                          }
                      }
                    }
                }
                vocab = Some(resolved)
              }
              JsonValue::Null => vocab = None
              _ =>
                return Err(
                  JsonLdError::InvalidContext("@vocab must be string or null"),
                )
            }
          "@base" =>
            match pair.1 {
              // 相对 @base：合并 + ".." 弹段（resolve_base_value）；绝对 → 原样
              JsonValue::String(b) =>
                base = Some(resolve_base_value(b, active.base))
              JsonValue::Null => base = None
              _ =>
                return Err(
                  JsonLdError::InvalidContext("@base must be string or null"),
                )
            }
          "@version" => {
            // 1.1 API：@version 接受串 "json-ld-1.1" 与数值 1.1（套件实证
            // 159 例全为数值形且期望成功——REC"须为串"被套件输入形态否决；
            // 数值 1.0 → 错，#tep03 负例校验边界）。1.0 模式切换（ActiveContext
            // 载入 processing_mode）挂后续批
            let version_is_11 = match pair.1 {
              JsonValue::String("json-ld-1.1") => true
              JsonValue::Number(v) =>
                if v == 1.1 {
                  true
                } else {
                  return Err(
                    JsonLdError::InvalidContext("invalid @version value"),
                  )
                }
              JsonValue::String(v) =>
                return Err(
                  JsonLdError::InvalidContext("invalid @version value (\{v})"),
                )
              _ =>
                return Err(
                  JsonLdError::InvalidContext("invalid @version value"),
                )
            }
            // #tep02 oracle：processingMode json-ld-1.0 与 @version:1.1 冲突 → 错
            if version_is_11 && options.processing_mode is JsonLd10 {
              return Err(
                JsonLdError::InvalidContext(
                  "processingMode json-ld-1.0 conflicts with @version: 1.1",
                ),
              )
            }
          }
          // 未实现 context 关键字（待办项——@protected 原落"term definition
          // must be…"的误分类，修正为 Unsupported：@protected 族 16 枚
          // 的待办去向是「@protected 批」，非 term 定义形态错误）
          // @propagate 已在对象臂入口预扫描（REC 4.1.2 步 2）——此处跳过
          "@propagate" => ()
          // @protected 同上（对象臂入口预扫描：默认保护位）
          "@protected" => ()
          "@language" =>
            // 默认语言（丙批——#t0022/#t0041/#ter09 oracle）：串设置/null
            // 重置；非串 → invalid default language
            match pair.1 {
              JsonValue::String(lang) => default_language = Some(lang)
              JsonValue::Null => default_language = None
              _ =>
                return Err(
                  JsonLdError::InvalidContext("invalid default language"),
                )
            }
          "@direction" =>
            // 默认方向（丙批——#tdi01 oracle）：ltr/rtl/null；其他 →
            // invalid base direction（#tdi08 同族）
            match pair.1 {
              JsonValue::Null => default_direction = None
              JsonValue::String(dir) =>
                if dir is ("ltr" | "rtl") {
                  default_direction = Some(dir)
                } else {
                  return Err(
                    JsonLdError::InvalidContext("invalid base direction"),
                  )
                }
              _ =>
                return Err(
                  JsonLdError::InvalidContext("invalid base direction"),
                )
            }
          "@import" => ()
          other => {
            // 关键字别名冲突（#ter26 oracle）：同关键字第二别名 → colliding keywords
            if other is "id" || other is "ID" {
              match keyword_owner.get("@id") {
                Some(prev_owner) =>
                  if prev_owner != other {
                    return Err(
                      JsonLdError::InvalidContext("colliding keywords"),
                    )
                  }
                None => keyword_owner["@id"] = other
              }
            }
            // term 名不得为相对 IRI 路径（#ter48 oracle："./something" →
            // invalid IRI mapping）——"." 开头的键是相对路径形态，不能作 term
            if other.get_char(0) is Some('.') {
              return Err(JsonLdError::InvalidIri("invalid IRI mapping"))
            }
            // 空 term 名（#ter52 oracle）→ invalid term definition
            if other is "" {
              return Err(JsonLdError::InvalidContext("invalid term definition"))
            }
            // term 定义（简单形态：term → IRI 字符串；null = 移除）。
            // 值 IRI 展开：vocab 位、对 in-progress terms 查表
            // （#t0072 oracle：重定义为自身时用 @vocab，非旧 term 定义）
            match pair.1 {
              JsonValue::String(iri) => {
                // 循环检测（⑤后半——#ter10 oracle）：值 = compact 形且 prefix =
                // 自身 term → cyclic IRI mapping
                if is_self_prefix_compact(iri, other) {
                  return Err(JsonLdError::InvalidContext("cyclic IRI mapping"))
                }
                // 自映射排除（#t0072/#t0071 oracle）：值 = term 自身时旧定义
                // 不参与查表——有 @vocab → vocab 拼接；有 prefix → compact；
                // 两者皆无 → 原样
                let lookup_terms = if iri == other {
                  terms_without(new_terms, other)
                } else {
                  new_terms
                }
                let building = ActiveContext::{
                  base,
                  vocab,
                  terms: lookup_terms,
                  previous: None,
                  default_language: None,
                  default_direction: None,
                  compact_by_iri: None,
                  compact_reverse: None,
                  compact_prefixes: None,
                }
                let expanded = match
                  IriExpander::expand_iri(_self, building, iri, false, true) {
                  Ok(k) => k
                  Err(e) => return Err(e)
                }
                // keyword 项互斥（#ter01 oracle）：**真关键字** term 映射到
                // 异关键字 → keyword redefinition（"@iri" 等 keyword 形态
                // 非真关键字者忽略不报——#t0005 oracle）
                if is_keyword(other) &&
                  is_keyword(expanded) &&
                  expanded != other {
                  return Err(
                    JsonLdError::InvalidContext("keyword redefinition"),
                  )
                }
                // 值为 keyword 形态非真关键字（#tpr37/#t0120 oracle 同族）：
                // 定义忽略——键回落 vocab 拼接（ignoreMe → vocab/ignoreMe）
                if has_keyword_form(expanded) && !is_keyword(expanded) {
                  continue
                }
                // term 名一致性检查（REC 4.2.2 @id 臂；#ter44 负例 oracle；
                // simple 臂与 td @id 臂同规则同源）
                match
                  StandardExpander::check_term_name_consistency(
                    _self, building, other, expanded, options,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
                match
                  StandardExpander::install_term_definition(
                    new_terms,
                    other,
                    TermDefinition::{
                      iri: Some(expanded),
                      datatype: None,
                      container: None,
                      reverse: None,
                      local_context: None,
                      context_base_url: definition_base_url(flags, options),
                      index_mapping: None,
                      graph_secondary: None,
                      is_protected: protected_default,
                      language_mapping: None,
                      direction_mapping: None,
                      is_prefix: None,
                      nest: None,
                      simple_form: true,
                      graph_set: false,
                      container_set: false,
                    },
                    flags.override_protected,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              // term: null → @id null 映射（REC 4.2.2：value 为 null 时视作
              // {"@id": null}）——term **保留**、IRI 映射为 null：展开期该键
              // 整体丢弃（#tin06 oracle：scoped context {"data": null} 下
              // "data" 键丢弃；此前按"移除定义"处理会 vocab 拼成属性，为误判）
              JsonValue::Null =>
                match
                  StandardExpander::install_term_definition(
                    new_terms,
                    other,
                    TermDefinition::{
                      iri: None,
                      datatype: None,
                      container: None,
                      reverse: None,
                      local_context: None,
                      context_base_url: definition_base_url(flags, options),
                      index_mapping: None,
                      graph_secondary: None,
                      is_protected: protected_default,
                      language_mapping: None,
                      direction_mapping: None,
                      is_prefix: None,
                      nest: None,
                      simple_form: false,
                      graph_set: false,
                      container_set: false,
                    },
                    flags.override_protected,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              // 对象形态 term 定义推迟到第二遍（#t0007 oracle：同 context
              // 后置 prefix 定义——简单 term——须对其可用）
              JsonValue::Object(td_pairs) => deferred_td.push((other, td_pairs))
              _ =>
                return Err(
                  JsonLdError::InvalidContext(
                    "term definition must be a string, object or null",
                  ),
                )
            }
          }
        }
      }
      // 第二遍：对象形态 term 定义（#t0007 oracle——简单定义此时全部就绪，
      // 后置 prefix 可用）
      for deferred in deferred_td {
        match
          StandardExpander::process_expanded_term_definition(
            _self,
            new_terms,
            base,
            vocab,
            protected_default,
            flags,
            options,
            deferred.0,
            deferred.1,
          ) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      Ok(ActiveContext::{
        base,
        vocab,
        terms: new_terms,
        previous: previous_after(active, propagate),
        default_language,
        default_direction,
        compact_by_iri: None,
        compact_reverse: None,
        compact_prefixes: None,
      })
    }
    _ =>
      Err(JsonLdError::InvalidContext("local context must be object or array"))
  }
}

///|
/// 远程 context 臂（REC 4.1.2 步 5.2：resolve -> skip -> overflow -> load -> recurse）
fn StandardExpander::process_remote_context(
  _self : StandardExpander,
  active : ActiveContext,
  context_ref : String,
  flags : ContextFlags,
  options : JsonLdOptions,
) -> Result[ActiveContext, JsonLdError] {
  let resolved = match resolve_context_reference(context_ref, flags, options) {
    Ok(url) => url
    Err(e) => return Err(e)
  }
  if !flags.validate_scoped && flags.remote_contexts.contains(resolved) {
    return Ok(active)
  }
  if flags.remote_contexts.length() >= CONTEXT_CHAIN_LIMIT {
    return Err(JsonLdError::ContextOverflow("context overflow: \{resolved}"))
  }
  let inner = match load_context_document(resolved, options) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let chain : Array[String] = []
  for url in flags.remote_contexts {
    chain.push(url)
  }
  chain.push(resolved)
  let inner_flags : ContextFlags = {
    propagate: flags.propagate,
    override_protected: flags.override_protected,
    base_url: Some(resolved),
    remote_contexts: chain,
    validate_scoped: flags.validate_scoped,
  }
  ContextProcessor::process_context(_self, active, inner, inner_flags, options)
}
