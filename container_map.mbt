///|
/// 同键属性值合并·索引版（@nest 异键合并索引化——原实现每条 incoming 线性扫目标
/// 数组，在"异键数 × 条目数"上 **O(P·M) 二次方**，实测 2× 输入 → 4× 耗时）。
/// 目标数组配 `Map[IRI, 槽位下标]`：命中 ⇒ 逐值追加（tn006 逐元素并值），未命中 ⇒
/// 追加新项并登记槽位。**顺序语义与原实现完全一致**（先见者占位、逐值追加到尾部）；
/// 索引由调用方在进入合并前建一次，此后由本函数维护。
/// 类型数组的追加由调用方直推。
fn merge_property_values(
  target : Array[(String, Array[ExpandedValue])],
  index : Map[String, Int32],
  pair : (String, Array[ExpandedValue]),
) -> Unit {
  match index.get(pair.0) {
    Some(slot) =>
      // 既有槽位：逐值追加（无需重建索引）
      for v in pair.1 {
        target[slot].1.push(v)
      }
    None => {
      index[pair.0] = target.length()
      target.push(pair)
    }
  }
}

///|
/// 集合位条目展开（文档级 @graph 批）：图内容逐项收集。自由浮动 @set/@list
/// 纯形节点对象先分派（#t0047 oracle）：@set = 透明（其值逐项并入集合）；
/// @list = 整体丢弃（含带属性节点——list 内容随 list 消亡）。
/// 常规分派 = 对象 → expand_object（值对象/free-floating 丢弃——#t0046 oracle：
/// 标量/值对象/@id-only 全弃）；标量 → 直接弃；嵌套数组 = 忽略（先验；无
/// oracle 不扩面）。顶层数组位的自由浮动 @set/@list 未落（同先验）。
fn StandardExpander::append_collection_item(
  self : StandardExpander,
  active : ActiveContext,
  item : JsonValue,
  options : JsonLdOptions,
  out : Array[ExpandedValue],
) -> Result[Unit, JsonLdError] {
  // 自由浮动 @set/@list 纯形节点对象分派（单键纯形才走；混合形态未校验，
  // 走常规分派由关键字臂 Unsupported 报错——先验，防过宽）
  match item {
    JsonValue::Object(pairs) =>
      if pairs.length() == 1 && pairs[0].0 is ("@set" | "@list") {
        match pairs[0].0 {
          "@set" => {
            // @set 透明：其值逐项并入集合（#t0047 set 臂：set 内标量弃、
            // 带属性节点保留）；非数组 = 单元素递归（C 组单元素包裹对偶）
            match pairs[0].1 {
              JsonValue::Array(set_items) =>
                for sub in set_items {
                  match
                    StandardExpander::append_collection_item(
                      self, active, sub, options, out,
                    ) {
                    Ok(_) => ()
                    Err(e) => return Err(e)
                  }
                }
              JsonValue::Null => () // @set: null 透明丢弃（先验）
              single =>
                match
                  StandardExpander::append_collection_item(
                    self, active, single, options, out,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
            }
            return Ok(())
          }
          "@list" => return Ok(()) // 整体丢弃：内容随 list 消亡（#t0047 list 臂）
          _ => ()
        }
      }
    _ => ()
  }
  // 常规分派：对象 → expand_object（graph-bearing 节点保留——is_free_floating
  // 已扩）；值对象/free-floating 弃
  match item {
    JsonValue::Object(_) => {
      // @graph / 集合位的递归调用（REC 13.4.6.1：from map 未传）⇒ 回退门照常作用
      let item_context = if active.previous is Some(_) &&
        !StandardExpander::is_value_or_id_shaped(self, active, item) {
        StandardExpander::revert_previous(active)
      } else {
        active
      }
      let expanded : ExpandedValue? = match
        StandardExpander::expand_object(self, item_context, item, None, options) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match expanded {
        Some(ExpandedValue::Node(node)) =>
          // 图内容 free-floating 门（#t0001 同族——@id-only/无属性节点弃；
          // graph 字段节点不受此门（is_free_floating 已扩））；frameExpansion
          // 显式放行——@id-only 帧根/子 pattern 合法（t0032 判定面）
          if is_free_floating(node) && !options.frame_expansion {
            ()
          } else {
            out.push(ExpandedValue::Node(node))
          }
        Some(ExpandedValue::Value(_)) => () // 值对象即弃（#t0046）
        Some(ExpandedValue::List(_)) => () // 自由浮动 list 产物丢弃（防御；与 @list 整弃一致）
        None => () // @value: null → 丢弃
      }
    }
    JsonValue::Null
    | JsonValue::Number(_)
    | JsonValue::Bool(_)
    | JsonValue::String(_) => ()
    JsonValue::Array(_) => () // 嵌套数组于集合位忽略（先验）
  }
  Ok(())
}

///|
/// type map 展开（@container @type；REC 13.8.3）：
/// ① **map context** = active 的 previous（存在即用，否则 active）——"type map 用
///    **类型索引项**的 scoped context，不用包含方的"（#tc013 oracle）；
/// ② 索引项（map 键）的 term 定义在 map context 中若有 local context → 套用
///    （#tm008 oracle）；
/// ③ 逐条目：expanded index = 键的 IRI 展开（vocab 位）；条目值为数组则逐项；
///    条目经**属性值展开**（含 coercion——#tm017 字符串经隐式 @id 成节点引用）；
/// ④ 每个展开项：expanded index ≠ @none ⇒ **前插** @type（#tm004 已有 @type 时前插；
///    #tm012 @none 及别名不加）
fn StandardExpander::expand_container_map(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  entries : Array[(String, JsonValue)],
  kind : ContainerType,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  // ① map context：@id/@type ⇒ previous 存在即回退；@index ⇒ 用 active（REC 13.8.3）
  let uses_previous = kind is (ContainerType::Type | ContainerType::Id)
  let mut map_context = if uses_previous {
    match active.previous {
      Some(_) => StandardExpander::revert_previous(active)
      None => active
    }
  } else {
    active
  }
  let expanded : Array[ExpandedValue] = []
  // index key（REC 13.8.3："Initialize index key to the key's index mapping in active
  // context, or @index, if it does not exist"）——None 表示缺省 @index
  let index_mapping = match active.terms.get(term) {
    Some(term_definition) => term_definition.index_mapping
    None => None
  }
  for entry in entries {
    let index_key = entry.0
    let index_value = entry.1
    // ② 仅 @type 容器：索引项的 scoped context（在 map context 中查 td；用元素级
    // 默认旗标——REC 此调用未传 override protected/propagate；#tm008 oracle）
    if kind is ContainerType::Type {
      map_context = match map_context.terms.get(index_key) {
        Some(term_definition) =>
          match term_definition.local_context {
            Some(local_context) =>
              match
                ContextProcessor::process_context(
                  self,
                  map_context,
                  local_context,
                  ContextFlags::element().with_context_base_url(
                    term_definition.context_base_url,
                  ),
                  options,
                ) {
                Ok(next) => next
                Err(e) => return Err(e)
              }
            None => map_context
          }
        None => map_context
      }
    }
    // ③ 索引与索引值（REC："Initialize expanded index to the result of IRI
    // expanding index"）
    let expanded_index = match
      IriExpander::expand_iri(self, map_context, index_key, false, true) {
      Ok(expanded_index) => expanded_index
      Err(e) => return Err(e)
    }
    let items = match index_value {
      JsonValue::Array(items) => items
      _ => [index_value]
    }
    // from map 语境（REC 递归调用传 true for from map）：**不回退 previous**——
    // 以"previous 已清空"的等价 context 表达（本批索引项展开的全部路径都按此）
    let item_context = ActiveContext::{
      base: map_context.base,
      vocab: map_context.vocab,
      terms: map_context.terms,
      previous: None,
      default_language: None,
      default_direction: None,
      compact_by_iri: None,
      compact_reverse: None,
      compact_prefixes: None,
    }
    for item in items {
      let item_values = match
        StandardExpander::expand_map_item_values(
          self, item_context, term, item, options,
        ) {
        Ok(values) => values
        Err(e) => return Err(e)
      }
      for item_value in item_values {
        // ④ 按容器种类写入索引语义（@none 及其别名一律跳过）
        if expanded_index != "@none" {
          match kind {
            ContainerType::Type =>
              // 前插 @type（已有 @type 时前插——#tm004 oracle）
              match item_value {
                ExpandedValue::Node(node) =>
                  node.types.insert(0, expanded_index)
                ExpandedValue::Value(literal) =>
                  // 值对象位：无 datatype 时写为 @type（先验；无 oracle）
                  if literal.datatype is None {
                    literal.datatype = Some(expanded_index)
                  }
                ExpandedValue::List(_) => ()
              }
            ContainerType::Index =>
              // 索引映射（index key ≠ @index）⇒ 索引键写成**一条属性**（REC 13.8.3
              // 子案例 1；#tpi06~#tpi10 oracle）；否则写 @index = 原始索引键（子案例 2）
              match index_mapping {
                Some(index_key_name) =>
                  match item_value {
                    ExpandedValue::Node(node) => {
                      // expanded index key = IRI 展开 index key（REC 13.8.3）
                      let index_property_iri = match
                        IriExpander::expand_iri(
                          self, item_context, index_key_name, false, true,
                        ) {
                        Ok(iri) => iri
                        Err(e) => return Err(e)
                      }
                      // re-expanded index = Value Expansion(active, index key, 索引)
                      let re_expanded = match
                        StandardExpander::expand_term_values_inner(
                          self,
                          item_context,
                          index_key_name,
                          JsonValue::String(index_key),
                          Some(index_key_name),
                          options,
                        ) {
                        Ok(values) =>
                          match values {
                            [first, ..] => first
                            [] => continue // 无值（防御；无 oracle）
                          }
                        Err(e) => return Err(e)
                      }
                      // index property values = [re-expanded] ++ 既有同 IRI 值
                      let mut merged = false
                      for i in 0..<node.properties.length() {
                        if node.properties[i].0 == index_property_iri {
                          let replacement : Array[ExpandedValue] = [re_expanded]
                          for v in node.properties[i].1 {
                            replacement.push(v)
                          }
                          node.properties[i] = (index_property_iri, replacement)
                          merged = true
                        }
                      }
                      if !merged {
                        node.properties.push(
                          (index_property_iri, [re_expanded]),
                        )
                      }
                    }
                    ExpandedValue::Value(_) =>
                      // "If item is a value object, it MUST NOT contain any extra
                      // properties; an invalid value object error"（#tpi05 oracle）
                      return Err(
                        JsonLdError::InvalidValue("invalid value object"),
                      )
                    ExpandedValue::List(_) => () // 先验：list 位无 oracle
                  }
                None =>
                  // 子案例 2：条目无 @index 时写 @index = 原始索引键
                  match item_value {
                    ExpandedValue::Node(node) =>
                      if node.index is None {
                        node.index = Some(index_key)
                      }
                    ExpandedValue::Value(literal) =>
                      if literal.index is None {
                        literal.index = Some(index_key)
                      }
                    ExpandedValue::List(_) => ()
                  }
              }
            ContainerType::Id =>
              // 条目无 @id 时写 @id = **document-relative、非 vocab 位**展开的索引
              // （REC："expanded index is set to the result of IRI expanding index
              // using true for document relative and false for vocab"；#tm005 oracle）
              match item_value {
                ExpandedValue::Node(node) =>
                  if node.id is None {
                    node.id = Some(
                      match
                        IriExpander::expand_iri(
                          self, item_context, index_key, true, false,
                        ) {
                        Ok(expanded_id) => expanded_id
                        Err(e) => return Err(e)
                      },
                    )
                  }
                _ => ()
              }
            _ => ()
          }
        }
        expanded.push(item_value)
      }
    }
  }
  Ok(expanded)
}

///|
/// language map 展开（@container @language；REC 13.8.2）：
/// 逐条目（语言键 → 值，值非数组则归一数组）：条目值为 **null 跳过**、**非串 →
/// invalid language map value**；产出 `{@value: item}`，语言键**非 @none**（含
/// **展开为 @none 的别名**）时加 `@language: 原始语言键`。
/// 本引擎暂无默认 base direction / td direction mapping ⇒ direction 恒 null（不产出
/// @direction）——#tdi04~#tdi07（term direction 面）挂「@direction 批」。
/// oracle：#tm009/#tm010（@none 与别名）/ #t0030（基本）/ #tl001（null 跳过）
fn StandardExpander::expand_language_map(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  entries : Array[(String, JsonValue)],
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  let _ = options
  // 方向三态解析（丙批——#tdi04~#tdi07 oracle）：term direction 成员
  // Set 覆盖 / Null 压制 / 未声明继承 context 默认方向；"@none" 键条目
  // 不附方向（#tdi07 同族语义：none 条目保持最小形态）
  let term_direction : String? = match active.terms.get(term) {
    Some(term_definition) =>
      match term_definition.direction_mapping {
        Some(LanguageMember::Set(dir)) => Some(dir)
        Some(LanguageMember::Null) => None
        None => active.default_direction
      }
    None => active.default_direction
  }
  let expanded : Array[ExpandedValue] = []
  for entry in entries {
    let language = entry.0
    let items = match entry.1 {
      JsonValue::Array(items) => items
      single => [single]
    }
    // @none 判定：键本身为 @none **或展开为 @none**（别名——#tm010 oracle）
    let is_none = match
      IriExpander::expand_iri(self, active, language, false, true) {
      Ok(expanded_language) => expanded_language is "@none"
      Err(_) => language is "@none"
    }
    for item in items {
      match item {
        JsonValue::Null => () // 条目值 null：跳过（#tl001 oracle）
        JsonValue::String(text) => {
          // @none 条目：语言与方向均不附（最小形态——#tdi07 对照）
          let language_tag = if is_none { None } else { Some(language) }
          let direction_tag : String? = if is_none {
            None
          } else {
            term_direction
          }
          expanded.push(
            ExpandedValue::Value(ExpandedLiteral::{
              value: text,
              datatype: None,
              language: language_tag,
              direction: direction_tag,
              raw: None,
              index: None,
              included: None,
            }),
          )
        }
        _ => return Err(JsonLdError::InvalidValue("invalid language map value"))
      }
    }
  }
  Ok(expanded)
}

///|
/// type map 条目的值展开（from map 语境——REC 13.8.3 递归调用）：属性值语义
/// （含 coercion / property-scoped / 不回退），数组逐项摊平；null 丢弃。
/// 不重入容器壳（容器已由外层键位处理）
fn StandardExpander::expand_map_item_values(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  item : JsonValue,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  match item {
    JsonValue::Array(items) => {
      let out : Array[ExpandedValue] = []
      for sub in items {
        match
          StandardExpander::expand_map_item_values(
            self, active, term, sub, options,
          ) {
          Ok(values) =>
            for v in values {
              out.push(v)
            }
          Err(e) => return Err(e)
        }
      }
      Ok(out)
    }
    _ =>
      StandardExpander::expand_term_values_inner(
        self,
        active,
        term,
        item,
        Some(term),
        options,
      )
  }
}

///|
/// 值对象性预扫（#tc020——任一键展开为 @value 即值对象形态，与键文档序
/// 无关；配套 @type 先至的 coercion 分路）
fn StandardExpander::has_value_key_shaped(
  self : StandardExpander,
  current : ActiveContext,
  pairs : Array[(String, JsonValue)],
) -> Bool {
  for p in pairs {
    let sibling = match
      IriExpander::expand_iri(self, current, p.0, false, true) {
      Ok(k) => k
      Err(_) => p.0
    }
    if sibling is "@value" {
      return true
    }
  }
  false
}

///|
/// @json 值对象识别（丁批——#tjs15/#tjs16/#tjs22 oracle）：同对象存在 vocab
/// 展开为 @type 的键、其值（可别名 term，"json" → @json）展开为 @json
fn StandardExpander::is_json_value_object(
  self : StandardExpander,
  current : ActiveContext,
  pairs : Array[(String, JsonValue)],
) -> Bool {
  let mut is_json_value = false
  for p in pairs {
    let sibling = match
      IriExpander::expand_iri(self, current, p.0, false, true) {
      Ok(k) => k
      Err(_) => p.0
    }
    match (sibling, p.1) {
      ("@type", JsonValue::String(t)) => {
        let expanded_type = match
          IriExpander::expand_iri(self, current, t, false, true) {
          Ok(k) => k
          Err(_) => t
        }
        if expanded_type is "@json" {
          is_json_value = true
        }
      }
      _ => ()
    }
  }
  is_json_value
}

///|
/// list/set 对象拦截与展开（C 组——判据①）：值对象键纯 {@list} 或纯 {@set}
/// （混入他键/双键 → invalid set or list object——#ter41 oracle）。
/// @list → [List(元素)]（元素经 expand_list_item——1.0 list-of-lists 门控）；
/// @set → 元素摊平为属性多值（不包 wrapper——#t0004 oracle）。
/// Ok(None) = 非 list/set 对象（调用方走既有路由）
fn StandardExpander::expand_list_set_object(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  obj_pairs : Array[(String, JsonValue)],
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue]?, JsonLdError] {
  let mut list_value : JsonValue? = None
  let mut set_value : JsonValue? = None
  let mut index_value : String? = None
  let mut impure = false
  for pair in obj_pairs {
    // 键别名识别（t0014 批——REC 键归一先于对象形态判定）：别名 term（"set" →
    // "@set"）与裸键（#t0004 oracle 不变）同路命中拦截；普通属性键两查皆否
    // → impure 走既有路由
    if StandardExpander::key_expands_to_keyword(self, active, pair.0, "@list") {
      list_value = Some(pair.1)
    } else if StandardExpander::key_expands_to_keyword(
        self,
        active,
        pair.0,
        "@set",
      ) {
      set_value = Some(pair.1)
    } else if StandardExpander::key_expands_to_keyword(
        self,
        active,
        pair.0,
        "@index",
      ) {
      // @index 随 @list 值对象合法（#t0041 oracle——index 挂 list 贯通压缩；
      // 非 impure）
      match pair.1 {
        JsonValue::String(index_word) => index_value = Some(index_word)
        _ => impure = true
      }
    } else {
      impure = true
    }
  }
  if list_value is None && set_value is None {
    let no_values : Array[ExpandedValue]? = None
    return Ok(no_values)
  }
  if impure || (list_value is Some(_) && set_value is Some(_)) {
    return Err(JsonLdError::InvalidList("invalid set or list object"))
  }
  let outcome : Result[Array[ExpandedValue]?, JsonLdError] = match list_value {
    Some(list_items) => {
      // 非数组 @list 值 = 单元素 list（#t0004 oracle："@list": "one item" →
      // {"@list": [{"@value": ...}]}）
      let items = match list_items {
        JsonValue::Array(items) => items
        single => [single]
      }
      let out : Array[ExpandedValue] = []
      for item in items {
        match
          StandardExpander::expand_list_item(self, active, term, item, options) {
          Ok(Some(v)) => out.push(v)
          Ok(None) => () // null 元素丢弃（1.1）
          Err(e) => return Err(e)
        }
      }
      // 1.0 模式：list 内嵌 list = list of lists（#ter32 oracle）
      if options.processing_mode is JsonLd10 {
        for v in out {
          match v {
            ExpandedValue::List(_) =>
              return Err(JsonLdError::InvalidList("list of lists"))
            _ => ()
          }
        }
      }
      let wrapped : Array[ExpandedValue]? = Some([
        ExpandedValue::List(out, index=index_value),
      ])
      Ok(wrapped)
    }
    None =>
      match set_value {
        Some(JsonValue::Array(items)) => {
          let out : Array[ExpandedValue] = []
          for item in items {
            match
              StandardExpander::expand_term_values_inner(
                self,
                active,
                term,
                item,
                None,
                options,
              ) {
              Ok(vs) =>
                for v in vs {
                  out.push(v)
                }
              Err(e) => return Err(e)
            }
          }
          let values : Array[ExpandedValue]? = Some(out)
          Ok(values)
        }
        Some(single) =>
          match
            StandardExpander::expand_term_values_inner(
              self,
              active,
              term,
              single,
              None,
              options,
            ) {
            Ok(vs) => {
              let values : Array[ExpandedValue]? = Some(vs)
              Ok(values)
            }
            Err(e) => Err(e)
          }
        None => {
          let no_values : Array[ExpandedValue]? = None
          Ok(no_values)
        }
      }
  }
  outcome
}

///|
/// list 元素展开（C 组——判据②）：数组 → 嵌套 List（1.1——#tli05/#tli07
/// oracle；1.0 → list of lists——#ter24 oracle）；list/set 对象 → 拦截器
/// 递归（#tli01 oracle：嵌套 @list 保留）；其余 → expand_term_values 单值
/// （coercion 保持 term 上下文——#t0023/#tli03 oracle）。
/// Ok(None) = null 元素丢弃（1.1）；递归一律走 expand_term_values_inner
///（容器包裹仅外层壳一次——防重入）
fn StandardExpander::expand_list_item(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  item : JsonValue,
  options : JsonLdOptions,
) -> Result[ExpandedValue?, JsonLdError] {
  match item {
    JsonValue::Array(inner) => {
      if options.processing_mode is JsonLd10 {
        return Err(JsonLdError::InvalidList("list of lists"))
      }
      let out : Array[ExpandedValue] = []
      for el in inner {
        match
          StandardExpander::expand_list_item(self, active, term, el, options) {
          Ok(Some(v)) => out.push(v)
          Ok(None) => () // null 元素丢弃（1.1）
          Err(e) => return Err(e)
        }
      }
      let nested : ExpandedValue? = Some(ExpandedValue::List(out, index=None))
      Ok(nested)
    }
    JsonValue::Object(obj_pairs) =>
      if obj_pairs.length() > 0 &&
        (obj_pairs[0].0 is "@list" || obj_pairs[0].0 is "@set") {
        match
          StandardExpander::expand_list_set_object(
            self, active, term, obj_pairs, options,
          ) {
          Ok(Some(vs)) => {
            if options.processing_mode is JsonLd10 {
              for v in vs {
                match v {
                  ExpandedValue::List(_) =>
                    return Err(JsonLdError::InvalidList("list of lists"))
                  _ => ()
                }
              }
            }
            if vs.length() == 1 {
              let single : ExpandedValue? = Some(vs[0])
              Ok(single)
            } else {
              let grouped : ExpandedValue? = Some(
                ExpandedValue::List(vs, index=None),
              )
              Ok(grouped)
            }
          }
          Ok(None) =>
            Err(JsonLdError::InvalidList("invalid set or list object"))
          Err(e) => Err(e)
        }
      } else {
        match
          StandardExpander::expand_term_values_inner(
            self,
            active,
            term,
            item,
            None,
            options,
          ) {
          Ok(vs) => {
            let first : ExpandedValue? = if vs.length() > 0 {
              Some(vs[0])
            } else {
              None
            }
            Ok(first)
          }
          Err(e) => Err(e)
        }
      }
    JsonValue::Null => {
      let none_value : ExpandedValue? = None
      Ok(none_value)
    }
    _ =>
      match
        StandardExpander::expand_term_values_inner(
          self,
          active,
          term,
          item,
          None,
          options,
        ) {
        Ok(vs) => {
          let first : ExpandedValue? = if vs.length() > 0 {
            Some(vs[0])
          } else {
            None
          }
          Ok(first)
        }
        Err(e) => Err(e)
      }
  }
}

///|
/// graph 容器展开（@graph 容器族——形态表见 todo §J2 开工项）：
/// 裸/@set → 逐值包成 graph 节点（{"@graph": [...]}——graph 对象值也再包一层，
/// #t0102/#t0104 oracle）；@id → map 键 vocab 展开写条目 @id（保留既有——
/// id map 语义，#t0085）；@index → 键原样写条目 @index、"@none" 直出（#tm013）；
/// 条目值 = 既有 graph 对象 → 不二次包裹仅附键（#t0084/#t0087 oracle）；
/// 数组条目逐项、@index 附挂每个子项（#t0105 oracle）。值形态递归一律走
/// expand_term_values_inner（防容器壳重入——const §5）
fn StandardExpander::expand_graph_container(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  value : JsonValue,
  secondary : ContainerType?,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  match secondary {
    Some(ContainerType::Id) | Some(ContainerType::Index) => {
      // map 形态：值须 map（"Do not expand if value is not a map" 族语义）
      let entries = match value {
        JsonValue::Object(entries) => entries
        _ =>
          return Err(JsonLdError::InvalidValue("invalid graph container value"))
      }
      let out : Array[ExpandedValue] = []
      for entry in entries {
        // @none 别名识别（vocab 位展开——term 别名 "none": "@none"，
        // #tm014 oracle；字面 "@none"——#tm015/#tm013 oracle）：识别为 @none
        // 的条目直出不附挂
        let none_key = match
          IriExpander::expand_iri(self, active, entry.0, false, true) {
          Ok(k) => k is "@none"
          Err(_) => false
        }
        // @id 附挂值用 @id 值位旗（vocab=false/docRel=true——@id map 同款，
        // REC 明文，同形异判表「索引键展开旗位」行）
        let attach_id : String? = match secondary {
          Some(ContainerType::Id) =>
            if none_key {
              None
            } else {
              match
                IriExpander::expand_iri(self, active, entry.0, true, false) {
                Ok(k) => Some(k)
                Err(e) => return Err(e)
              }
            }
          _ => None
        }
        // 索引映射属性（@index mapping 语义在 graph 容器内的延伸——#tpi11）：
        // td 存原始名（const §5 两用值），用时 vocab 展开成属性 IRI；
        // 条目键（原串）成其值对象。@none/"@none" 映射不写
        let index_property : (String, ExpandedValue)? = match secondary {
          Some(ContainerType::Index) =>
            if none_key {
              None
            } else {
              match active.terms.get(term) {
                Some(term_definition) =>
                  match term_definition.index_mapping {
                    Some(mapping_name) =>
                      if mapping_name is "@none" {
                        None
                      } else {
                        match
                          IriExpander::expand_iri(
                            self, active, mapping_name, false, true,
                          ) {
                          Ok(prop_iri) => {
                            let index_value : (String, ExpandedValue) = (
                              prop_iri,
                              literal_of(entry.0, None),
                            )
                            Some(index_value)
                          }
                          Err(e) => return Err(e)
                        }
                      }
                    None => None
                  }
                None => None
              }
            }
          _ => None
        }
        // @index 附挂值 = 原始键名（两用值存原始形态——const §5）；**有索引
        // 映射时键走映射属性、不写 @index**（二者互斥——#tpi11 oracle）
        let attach_index : String? = if index_property is Some(_) {
          None
        } else {
          match secondary {
            Some(ContainerType::Index) =>
              if none_key {
                None
              } else {
                Some(entry.0)
              }
            _ => None
          }
        }
        // 条目值：数组逐项（每项独立 graph 对象、共享键附挂——#t0105）；单值单项
        let items = match entry.1 {
          JsonValue::Array(items) => items
          _ => [entry.1]
        }
        for item in items {
          match
            StandardExpander::expand_term_values_inner(
              self,
              active,
              entry.0,
              item,
              Some(entry.0),
              options,
            ) {
            Ok(vs) =>
              for v in vs {
                match v {
                  ExpandedValue::Node(node) =>
                    if node.graph is None {
                      // 普通节点条目 → 包成 graph 对象，键附挂**包裹层**
                      //（内层值节点不落 @index——#t0082 oracle）；
                      // 索引映射属性同层（#tpi11 oracle：与 @graph 同级）
                      let entry_properties : Array[
                        (String, Array[ExpandedValue]),
                      ] = match index_property {
                        Some((prop_iri, index_value)) =>
                          [(prop_iri, [index_value])]
                        None => []
                      }
                      let wrapped = ExpandedNode::{
                        id: attach_id,
                        types: [],
                        properties: entry_properties,
                        reverse_props: [],
                        graph: Some([ExpandedValue::Node(node)]),
                        included: None,
                        index: attach_index,
                      }
                      out.push(ExpandedValue::Node(wrapped))
                    } else {
                      // 既有 graph 对象：不二次包裹，键就地附挂
                      //（#t0084/#t0087 oracle）
                      match attach_id {
                        Some(id_key) =>
                          if node.id is None {
                            node.id = Some(id_key)
                          }
                        None => ()
                      }
                      match attach_index {
                        Some(index_key) => node.index = Some(index_key)
                        None => ()
                      }
                      match index_property {
                        Some((prop_iri, index_value)) =>
                          node.properties.push((prop_iri, [index_value]))
                        None => ()
                      }
                      out.push(ExpandedValue::Node(node))
                    }
                  _ => out.push(v)
                }
              }
            Err(e) => return Err(e)
          }
        }
      }
      Ok(out)
    }
    _ => {
      // 裸/@set：逐值包成 graph 节点（#t0079/#t0080/#t0102/#t0104 oracle——
      // graph 对象值也再包一层）
      let items = match value {
        JsonValue::Array(items) => items
        _ => [value]
      }
      let out : Array[ExpandedValue] = []
      for item in items {
        match
          StandardExpander::expand_term_values_inner(
            self,
            active,
            term,
            item,
            Some(term),
            options,
          ) {
          Ok(vs) =>
            for v in vs {
              let wrapper = ExpandedNode::{
                id: None,
                types: [],
                properties: [],
                reverse_props: [],
                graph: Some([v]),
                included: None,
                index: None,
              }
              out.push(ExpandedValue::Node(wrapper))
            }
          Err(e) => return Err(e)
        }
      }
      Ok(out)
    }
  }
}
