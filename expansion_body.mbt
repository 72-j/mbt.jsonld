///|
/// 字面量构造（raw = 原始标量：number/bool 保形；string 为 None）
fn literal_of(value : String, raw : JsonValue?) -> ExpandedValue {
  ExpandedValue::Value(ExpandedLiteral::{
    value,
    datatype: None,
    language: None,
    direction: None,
    raw,
    index: None,
    included: None,
  })
}

///|
/// 对象展开（①批 coercion + ③批 @context）：
/// @id（节点身份，绝对/bnode 校验）/ @type（节点类型数组 + 值对象 datatype 形态 A
/// 含四族验证）/ @value / @language / @direction（值对象族第一批）/
/// @context（③批解挂：process_context 构建/继承新 context，循环内经 current 传播）/
/// 非关键字键 → expand_term 属性位累加（键经 IRI 链展开）。
fn StandardExpander::expand_object(
  self : StandardExpander,
  active : ActiveContext,
  element : JsonValue,
  _active_property : String?,
  options : JsonLdOptions,
) -> Result[ExpandedValue?, JsonLdError] {
  let pairs = match element {
    JsonValue::Object(pairs) => pairs
    _ => return Err(JsonLdError::InvalidValue("expand_object: not an object"))
  }
  let mut node_id : String? = None
  let types : Array[String] = []
  let properties : Array[(String, Array[ExpandedValue])] = []
  // 属性槽位索引（平铺属性合并索引化）：同 IRI 属性合并
  // （壬子批 #t0034/#t0114 oracle）原为逐键线性扫全量 properties ⇒ O(P²)。
  // 与 J2 nest 合并索引（函数尾 property_index）同纪律：整段建一次、由
  // merge_property_values 维护、顺序语义不变（先见者占位、逐值追加尾部）。
  let property_index : Map[String, Int32] = Map([])
  let reverse_props : Array[(String, Array[ExpandedValue])] = []
  let mut node_graph : Array[ExpandedValue]? = None
  // 节点/值对象位 @index（@index mapping 批——#t0036 oracle；值对象位在收尾挂字面量）
  let mut node_index : String? = None
  // 节点位 @nest 条目收集（nest 纯形批 + scoped-context 批——REC 13.4.14：
  // 主键循环中只收集，循环后延后处理；文档序）。条目携带该键的**属性作用域
  // context**（scoped-context 批——#tc037/#tc038 oracle：@nest 别名 term 的
  // local context 在其值展开时套用）
  let nest_entries : Array[(ActiveContext, JsonValue)] = []
  // Included Blocks 收集（@included 纯形批——主键循环中只收集不展开，
  // 循环后延后处理；值对象位同样收集——#tin05 oracle 保形）
  let included_values : Array[JsonValue] = []
  let included_nodes : Array[ExpandedNode] = []
  let mut literal : ExpandedLiteral? = None
  let mut is_value_object = false
  let mut saw_value = false // @value 成员可见（丙批后缀规则：language-only 值对象丢弃）
  let mut has_datatype = false
  // @type 先至挂起位（#tc020——值对象 @type 在 @value 之前出现时 literal
  // 尚未建，直接赋值落空；@value 建立后统一回填）
  let mut pending_dt : String? = None
  let mut has_language = false
  let mut has_direction = false
  // 元素级 @context 先于主键循环处理（REC 5.1.2 次序：previous 回退 → property-scoped
  // → **元素级 @context** → type-scoped → 主键循环）——文档中排在 @context 之前的键
  // 亦须看到它（#t0073 oracle："@context not first property"）
  let mut current = match element_context_value(pairs) {
    Some(JsonValue::Null) => initial_context(options)
    Some(local_context) =>
      match
        ContextProcessor::process_context(
          self,
          active,
          local_context,
          ContextFlags::element(),
          options,
        ) {
        Ok(next) => next
        Err(e) => return Err(e)
      }
    None => active
  }
  // type-scoped context 快照（REC 5.1.2："Initialize type-scoped context to active
  // context. This is used for expanding values that may be relevant to any previous
  // type-scoped context."）——**@type 值自身**用快照展开（#tc014/#tc018 oracle：
  // 空化/无 vocab 的 type-scoped context 不得影响 @type 值展开），其余键用套用后
  // 的 current
  let type_scoped_context = current
  // 套用 type-scoped contexts（快照=上；应用累积到 current，propagate=false）
  current = match
    StandardExpander::apply_type_scoped_contexts(self, current, pairs, options) {
    Ok(next) => next
    Err(e) => return Err(e)
  }
  // frameExpansion 值 pattern 预扫（spec §8.97 值 pattern 批）：对象含
  // @value/@type/@language 任一**非串形**成分（{} 通配 / 数组清单）⇒ 本对象
  // 为值 pattern 模式——三键全走成分保形（String 形亦保形，免撞值对象
  // datatype/language 门；t0036-45 判定面）
  let mut frame_value_pattern = false
  if options.frame_expansion {
    for scan_pair in pairs {
      match scan_pair.0 {
        "@value" | "@type" | "@language" =>
          if !(scan_pair.1 is JsonValue::String(_)) {
            frame_value_pattern = true
          }
        _ => ()
      }
    }
  }
  for pair in pairs {
    // null IRI 映射 term（"term": null / {"@id": null}——scoped-context 批）：
    // IRI 展开返回 null ⇒ 键整体丢弃（REC 5.1.2：expanded property 为 null 即
    // drop key）。#tin06 oracle：scoped context {"data": null} 下的 "data" 键
    // 丢弃——若按"移除定义"处理则会 vocab 拼成属性，是为误判
    let term_iri_is_null = match current.terms.get(pair.0) {
      Some(term_definition) => term_definition.iri is None
      None => false
    }
    if term_iri_is_null {
      continue
    }
    // 键归一（#ter51 oracle + #t0119 扩）：一律经 IRI 链展开一次——真关键字
    // 原样（keyword 形态步 1）、@-term 键命中查表、别名 term 汇流关键字位
    let expanded_key = match
      IriExpander::expand_iri(self, current, pair.0, false, true) {
      Ok(k) => k
      Err(e) => return Err(e)
    }
    // 关键字位判定按归一键：字面关键字与别名 term 汇流
    let routes_to_keyword = expanded_key.get_char(0) is Some('@')
    // 值 pattern 成分保形（值 pattern 模式——三键含 String 形全保形：
    // @type 串须 IRI 展开、@value/@language 串词形；{} 通配 = 空 pattern
    // 标桩；数组 = 清单摊开；null = 无）
    if frame_value_pattern {
      match expanded_key {
        "@value" | "@type" | "@language" => {
          let component_values : Array[ExpandedValue] = []
          match pair.1 {
            JsonValue::Array(items) =>
              for item in items {
                match
                  self.frame_value_pattern_component(
                    current, expanded_key, item,
                  ) {
                  Ok(Some(one)) => component_values.push(one)
                  Ok(None) => ()
                  Err(e) => return Err(e)
                }
              }
            single_value =>
              match
                self.frame_value_pattern_component(
                  current, expanded_key, single_value,
                ) {
                Ok(Some(one)) => component_values.push(one)
                Ok(None) => ()
                Err(e) => return Err(e)
              }
          }
          properties.push((expanded_key, component_values))
          continue
        }
        _ => ()
      }
    }
    // frameExpansion reverse-term pattern 保形（t0029 判定面）：
    // term 定义带 @reverse ⇒ 值位是**反向 pattern**（非反向 map）——{}
    // 通配/@default 保形入 reverse_props（键 = td 的 reverse IRI）。字面
    // "@reverse" 键（t0028 map 形）走原臂不受扰
    if options.frame_expansion && !frame_value_pattern {
      match current.terms.get(pair.0) {
        Some(term_definition) =>
          match term_definition.reverse {
            Some(rev) => {
              let rev_pattern : ExpandedNode = match pair.1 {
                JsonValue::Object(value_pairs) => {
                  let mut has_default_key = false
                  let default_raw : Array[JsonValue] = []
                  let mut has_value_key = false
                  for vp in value_pairs {
                    if vp.0 is "@default" {
                      has_default_key = true
                      match vp.1 {
                        JsonValue::Array(items) =>
                          for item in items {
                            default_raw.push(item)
                          }
                        single => default_raw.push(single)
                      }
                    }
                    if vp.0 is "@value" {
                      has_value_key = true
                    }
                  }
                  if has_default_key && !has_value_key {
                    let default_values : Array[ExpandedValue] = []
                    for raw in default_raw {
                      match self.frame_preserve_default(current, raw, options) {
                        Ok(values) =>
                          for v in values {
                            default_values.push(v)
                          }
                        Err(e) => return Err(e)
                      }
                    }
                    {
                      id: None,
                      types: [],
                      properties: [("@default", default_values)],
                      reverse_props: [],
                      graph: None,
                      included: None,
                      index: None,
                    }
                  } else {
                    match
                      StandardExpander::expand_element(
                        self,
                        current,
                        pair.1,
                        _active_property,
                        options,
                      ) {
                      Ok(Some(ExpandedValue::Node(pattern_node))) =>
                        pattern_node
                      // Err 传播（t0054——嵌套校验错不吞）
                      Err(e) => return Err(e)
                      Ok(_) => frame_empty_pattern()
                    }
                  }
                }
                _ => frame_empty_pattern()
              }
              reverse_props.push((rev, [ExpandedValue::Node(rev_pattern)]))
              continue
            }
            None => ()
          }
        None => ()
      }
    }
    if !routes_to_keyword {
      if options.frame_expansion {
        match
          self.expand_object_frame_property(
            current,
            expanded_key,
            pair.1,
            _active_property,
            options,
            properties,
          ) {
          Ok(FramePropDrop) => continue
          Ok(FramePropPushed) => continue
          Ok(FramePropUnhandled) => ()
          Err(e) => return Err(e)
        }
      }
      // 值对象形态的**整体丢弃**预扫描（REC：被丢弃的值对象其属性不产出；
      // 区别于 t0004 空数组字面值保留）：
      // - @value: null（#t0019 oracle）
      // - 仅 @language/@direction 无 @value（#t0008 oracle：drop-lang-only）
      if pair.1 is JsonValue::Object(value_pairs) {
        let mut has_value_member = false
        let mut has_value_null = false
        let mut only_lang_dir = true
        for vp in value_pairs {
          match vp.0 {
            "@value" => {
              has_value_member = true
              if vp.1 is JsonValue::Null {
                has_value_null = true
              }
            }
            "@language" | "@direction" | "@type" => ()
            _ => only_lang_dir = false
          }
        }
        // @json 值对象显式放行（#tjs22 oracle：@type @json 的 null 字面量保留）
        let is_json_value = StandardExpander::is_json_value_object(
          self, current, value_pairs,
        )
        if (has_value_null || (only_lang_dir && !has_value_member)) &&
          !is_json_value {
          continue
        }
      }
      // null 值属性整体丢弃（#t0003 oracle；区别于空数组字面值保留——
      // #t0004 oracle：set3: [] 保留）；**@json term 显式放行**——null 即
      // JSON null 字面量（#tjs18 oracle）
      if pair.1 is JsonValue::Null {
        let json_null_member = match current.terms.get(pair.0) {
          Some(term_definition) => term_definition.datatype is Some("@json")
          None => false
        }
        if !json_null_member {
          continue
        }
      }
      // term 位（_term 缺省路由）：键已归一；属性值展开，键合法即累加
      let values = match
        StandardExpander::expand_term(
          self,
          current,
          pair.0,
          pair.1,
          _active_property,
          options,
        ) {
        Ok(values) => values
        Err(e) => return Err(e)
      }
      // reverse 项路由（reverse 批——#t0042/#t0049 oracle）：值进主体
      // @reverse 映射；值对象/@list 形态 → invalid reverse property value
      //（#ter36 oracle）
      match current.terms.get(pair.0) {
        Some(term_definition) =>
          match term_definition.reverse {
            Some(rev) => {
              for v in values {
                match v {
                  ExpandedValue::List(_) | ExpandedValue::Value(_) =>
                    return Err(
                      JsonLdError::InvalidValue(
                        "invalid reverse property value",
                      ),
                    )
                  _ => ()
                }
              }
              reverse_props.push((rev, values))
              continue
            }
            None => ()
          }
        None => ()
      }
      // 键合法性：绝对 IRI 或 bnode 标签（规范：expanded property 可为 blank
      // node identifier——scheme-ALPHA 收紧后 bnode 在此显式放行）；
      // 空数组属性无条件保留（#t0004 oracle：set1~set5 无 term 定义亦保留
      // "set1": [] 空数组——键合法性门不受影响）；同 IRI 属性合并（壬子批——
      // #t0034/#t0114 oracle：多键同展一 IRI → 单键累加，按输入文档顺序）
      if is_valid_absolute_iri(expanded_key) || is_bnode_label(expanded_key) {
        // 同 IRI 属性合并（壬子批 #t0034/#t0114 oracle：多键同展一 IRI →
        // 单键累加，按输入文档顺序）——索引化（原逐键线性扫 ⇒
        // O(P²)；槽位语义与 merge_property_values 全同）
        merge_property_values(
          properties,
          property_index,
          (expanded_key, values),
        )
      }
      continue
    }
    // 关键字分派（按键名；@vocab/@base 等 context 层七键走手写——@context 批）
    match expanded_key {
      "@id" =>
        match
          self.expand_object_id_arm(
            current,
            is_value_object,
            pair.1,
            options,
            properties,
          ) {
          Ok(IdSet(id)) => node_id = id
          Ok(IdPushed) => ()
          Err(e) => return Err(e)
        }
      // @type 双侧：值对象内 = datatype（coercion 形态 A）；节点侧 = 类型数组。
      // 值展开一律用 **type-scoped 快照**（REC 5.1.2 @type 步："IRI expanding
      // each of its values using type-scoped context for active context"；
      // #tc014/#tc018 oracle）。值对象性预扫（#tc020——@type 在 @value 之前
      // 出现时 is_value_object 尚未置位，文档序依赖 ⇒ 键形态先判）
      "@type" => {
        // frameExpansion @type 位 pattern 保形（帧旗批——t0031 match-none /
        // {} 通配判定面）：数组（IRI 清单，可混 {} 通配）/ 对象 {} 通配 ⇒
        // properties @ 键（空数组 = match-none 保形）；串形走 types 字段
        // 原路（t0005/t0026 oracle 不扰）
        // 可达性注记：本 pattern 带仅经**别名键**携带
        // 非串值可达——frame_value_pattern 预扫（扫原始键）会把字面 "@type"
        // 的 Array/Object/Null 值劫往值 pattern 成分带（成分带内有 bnode 拒
        // 孪生门）；别名 term（如 "type"→"@type"）预扫看不到原始键，携非串值
        // 直达此处。拆带前须先统一预扫键规则（扩到别名展开后键）——那是语义
        // 变更，非清理，勿单方面动手。
        if options.frame_expansion {
          match self.frame_type_patterns(type_scoped_context, pair.1) {
            Ok(Some(type_patterns)) => {
              properties.push(("@type", type_patterns))
              continue
            }
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        }
        if StandardExpander::has_value_key_shaped(self, current, pairs) {
          is_value_object = true
        }
        match pair.1 {
          JsonValue::String(t) =>
            if is_value_object {
              // 形态 A：显式 @type → datatype（合法性校验——#t0123）
              match
                IriExpander::expand_iri(
                  self, type_scoped_context, t, true, true,
                ) {
                Ok(dt) =>
                  if dt is "@json" {
                    // @json 值对象直通（丁批——#tjs15/#tjs16 oracle）：datatype
                    // = @json，@value 允许任意 JSON（见 @value 臂 Array/Object）
                    has_datatype = true
                    match literal {
                      Some(l) => l.datatype = Some("@json")
                      None => pending_dt = Some("@json")
                    }
                  } else if !is_valid_absolute_iri(dt) {
                    return Err(JsonLdError::InvalidValue("invalid typed value"))
                  } else if has_language {
                    // @type 与 @language 互斥（#ter38）
                    return Err(
                      JsonLdError::InvalidValue("invalid value object"),
                    )
                  } else if has_direction {
                    // @type 与 @direction 互斥（#tdi09，direction-在前序）
                    return Err(
                      JsonLdError::InvalidValue("invalid value object"),
                    )
                  } else if has_datatype {
                    return Err(JsonLdError::InvalidValue("invalid typed value"))
                  } else {
                    has_datatype = true
                    match literal {
                      Some(l) => l.datatype = Some(dt)
                      None => pending_dt = Some(dt)
                    }
                  }
                Err(e) => return Err(e)
              }
            } else {
              match
                IriExpander::expand_iri(
                  self, type_scoped_context, t, true, true,
                ) {
                Ok(dt) => types.push(dt)
                Err(e) => return Err(e)
              }
            }
          JsonValue::Array(many) =>
            if is_value_object {
              // 值对象 @type 多值 → invalid typed value（#ter54）
              return Err(JsonLdError::InvalidValue("invalid typed value"))
            } else {
              for t in many {
                match t {
                  JsonValue::String(iri) =>
                    match
                      IriExpander::expand_iri(
                        self, type_scoped_context, iri, true, true,
                      ) {
                      Ok(dt) => types.push(dt)
                      Err(e) => return Err(e)
                    }
                  _ =>
                    return Err(
                      JsonLdError::InvalidValue("invalid type value"), // #ter28 同族
                    )
                }
              }
            }
          _ => return Err(JsonLdError::InvalidValue("invalid type value")) // #ter28
        }
      }
      "@value" => {
        is_value_object = true
        saw_value = true
        literal = match
          self.expand_object_value_arm(current, pairs, pair.1, literal) {
          Ok(lit) => lit
          Err(e) => return Err(e)
        }
      }
      "@language" =>
        // @language：与 datatype 互斥（#ter38）；键序无关（先记后合）；
        // language-only 对象 = 值对象形态（t0008：无 @value 成员 → 丢弃）
        match pair.1 {
          JsonValue::String(lang) => {
            if has_datatype {
              return Err(JsonLdError::InvalidValue("invalid value object"))
            }
            is_value_object = true
            has_language = true
            match literal {
              Some(existing) => existing.language = Some(lang)
              None =>
                literal = Some(ExpandedLiteral::{
                  value: "",
                  datatype: None,
                  language: Some(lang),
                  direction: None,
                  raw: None,
                  index: None,
                  included: None,
                })
            }
          }
          JsonValue::Null =>
            match literal {
              Some(existing) => existing.language = None
              None => ()
            }
          _ =>
            return Err(
              JsonLdError::InvalidValue("@language must be a string or null"),
            )
        }
      "@direction" =>
        // @direction：与 datatype 互斥（#tdi09）；direction-only 对象同值对象
        // 形态（t0008 同族）
        match pair.1 {
          JsonValue::String(dir) => {
            if has_datatype {
              return Err(JsonLdError::InvalidValue("invalid value object"))
            }
            is_value_object = true
            has_direction = true
            match literal {
              Some(existing) => existing.direction = Some(dir)
              None =>
                literal = Some(ExpandedLiteral::{
                  value: "",
                  datatype: None,
                  language: None,
                  direction: Some(dir),
                  raw: None,
                  index: None,
                  included: None,
                })
            }
          }
          JsonValue::Null =>
            match literal {
              Some(existing) => existing.direction = None
              None => ()
            }
          _ =>
            return Err(
              JsonLdError::InvalidValue("@direction must be a string or null"),
            )
        }
      "@context" =>
        // 已在主键循环前处理（REC 5.1.2 次序；#t0073 oracle）——此处跳过
        continue
      // 节点/值对象位 @index（REC 13.4.6："If value is not a string, an invalid
      // @index value error"；值对象位由结果挂字面量——#t0036 oracle：节点与字面量
      // 条目均可带 @index，且条目**已有** @index 保留）
      "@index" =>
        match pair.1 {
          JsonValue::String(index_value) => node_index = Some(index_value)
          _ => return Err(JsonLdError::InvalidValue("invalid @index value"))
        }
      "@reverse" =>
        match
          self.expand_object_reverse_arm(
            current,
            pair.1,
            options,
            properties,
            reverse_props,
          ) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      "@graph" =>
        match self.expand_object_graph_arm(current, pair.1, options) {
          Ok(Some(collected)) => node_graph = Some(collected)
          Ok(None) => ()
          Err(e) => return Err(e)
        }
      // 节点位 @nest（nest 纯形批——REC 13.4.14：主键循环中只收集不展开，
      // 主键循环后延后对...嵌套值展开与并入见循环后段（REC 步骤 14）。
      // 别名 term（IRI 即 @nest）归一汇流（tn002）。值对象位 @nest 无
      // oracle，循 @id 同款门（#ter37 先例）——invalid value object。
      // 臂体多语句须包块（MoonBit 臂体单表达式纪律——微复现实证）
      "@nest" => {
        if is_value_object {
          return Err(JsonLdError::InvalidValue("invalid value object"))
        }
        // 该键的属性作用域 context（scoped-context 批——#tc037/#tc038
        // oracle：@nest 别名 term 的 @context 作用于其值）
        let nest_context = match
          StandardExpander::apply_property_scoped_context(
            self,
            current,
            pair.0,
            options,
          ) {
          Ok(ctx) => ctx
          Err(e) => return Err(e)
        }
        match pair.1 {
          JsonValue::Array(items) =>
            for item in items {
              nest_entries.push((nest_context, item)) // 数组归一（tn007/tn008）
            }
          JsonValue::Null => () // 数组归一：null = 空（先验）
          single => nest_entries.push((nest_context, single))
        }
      }
      // 节点位 @included（Included Blocks 纯形批——REC：主键循环中只收集，
      // 循环后延后展开。值对象位不拒——#tin05 oracle：值对象内 @included
      // 保形且内层照常展开，区别于 @nest 的 invalid value object 门）
      "@included" =>
        match pair.1 {
          JsonValue::Array(items) =>
            for item in items {
              // 数组元素须为对象（#tin07 oracle：串 → invalid @included value）
              if item is JsonValue::Object(_) {
                included_values.push(item)
              } else {
                return Err(JsonLdError::InvalidValue("invalid @included value"))
              }
            }
          JsonValue::Object(_) => included_values.push(pair.1)
          JsonValue::Null => () // null = 空（先验，循 @graph/@nest 同款）
          _ => return Err(JsonLdError::InvalidValue("invalid @included value"))
        }
      _ =>
        // 未知 @ 键忽略（戊批——同前一枚：@ 前缀非关键字键不产出属性）。
        // frameExpansion 旗保形（帧旗批——spec §8.96）：framing 旗词形入
        // properties（keyword 键名），framing 算法读旗位；@embed 他值校验
        // （⇒ invalid @embed value）随 embed 状态机批
        if options.frame_expansion && is_framing_flag_key(expanded_key) {
          match pair.1 {
            JsonValue::String(word) => {
              // 负例 t0054（REC @embed 值域——true/false/@always/@once/
              // @never/@last；词表外 ⇒ invalid @embed value）
              if expanded_key is "@embed" &&
                !(word
                is ("true" | "false" | "@always" | "@once" | "@never" | "@last")) {
                return Err(JsonLdError::InvalidValue("invalid @embed value"))
              }
              properties.push((expanded_key, [literal_of(word, None)]))
            }
            JsonValue::Bool(flag) =>
              properties.push(
                (
                  expanded_key,
                  [literal_of(if flag { "true" } else { "false" }, None)],
                ),
              )
            _ => ()
          }
        }
    }
  }
  // @nest 延后处理（nest 纯形批——REC 步骤 14）：逐嵌套值须为节点对象且
  // 任一键展开为 @value 即拒（invalid @nest value）；递归展开后并入当前
  // 节点——排自身属性之后（tn003），嵌套 @nest 随递归自展（tn005），数组
  // 元素逐一合并（tn006/tn008）。文档序处理（ordered=false 时 nests 按
  // 收集序——tn004 双 nest 官方比对无序，保序结果同为合法置换）。
  // 合并索引（@nest 异键合并索引化）：**整段建一次**（进入合并前按当前槽位），
  // 之后由 merge_property_values 维护 ⇒ 每条 incoming 对 O(1) 查/追加
  // （原实现每条都线性扫目标数组 ⇒ O(P·M) 二次方）
  let property_index : Map[String, Int32] = Map([])
  for i in 0..<properties.length() {
    property_index[properties[i].0] = i
  }
  let reverse_index : Map[String, Int32] = Map([])
  for i in 0..<reverse_props.length() {
    reverse_index[reverse_props[i].0] = i
  }
  for nest_entry in nest_entries {
    let nest_context = nest_entry.0
    let nested = nest_entry.1
    let nested_pairs = match nested {
      JsonValue::Object(ps) => ps
      _ => return Err(JsonLdError::InvalidContext("invalid @nest value"))
    }
    // @value 键嗅探（REC 步骤 14："any key within nested value expands to @value"）：
    // 走 `key_expands_to_keyword` 快路（原实现每键跑一次完整 IRI 展开——常数因子）
    for nested_pair in nested_pairs {
      let raw_key = nested_pair.0
      if StandardExpander::key_expands_to_keyword(
          self, nest_context, raw_key, "@value",
        ) {
        return Err(JsonLdError::InvalidContext("invalid @nest value"))
      }
    }
    let nested_expanded = StandardExpander::expand_object(
      self, nest_context, nested, _active_property, options,
    )
    match nested_expanded {
      Ok(Some(ExpandedValue::Node(nested_node))) => {
        // 并入（REC 共享 result 语义）：@id 臂为赋值——嵌套覆盖先见者（先验，
        // 无 oracle）；类型/属性/反向逐值追加——同键并数组（tn006）；
        // @graph 并集（先验，无 oracle）
        match nested_node.id {
          Some(nested_id) => node_id = Some(nested_id)
          None => ()
        }
        for t in nested_node.types {
          types.push(t)
        }
        for prop_pair in nested_node.properties {
          merge_property_values(properties, property_index, prop_pair)
        }
        for rev_pair in nested_node.reverse_props {
          merge_property_values(reverse_props, reverse_index, rev_pair)
        }
        match (node_graph, nested_node.graph) {
          (Some(existing), Some(more)) =>
            for item in more {
              existing.push(item)
            }
          (None, Some(more)) => node_graph = Some(more)
          _ => ()
        }
      }
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  match
    self.expand_included_entries(
      current, included_values, included_nodes, options,
    ) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  // 形态判定：值对象（@value 键已见）优先于 node object——
  // @included 结果按形态挂载：值对象位挂字面量（#tin05 保形），节点位挂节点
  if is_value_object {
    match literal {
      Some(found) => {
        // language-only 值对象（无 @value 成员）→ 丢弃（#t0008 oracle：
        // "drop-lang-only" 不产出属性；placeholder literal 不升格）
        if !saw_value {
          return Ok(None)
        }
        // @type 先至挂起位回填（#tc020——文档序 @type 在 @value 前时
        // datatype 挂起至此回填）
        match pending_dt {
          Some(dt) => found.datatype = Some(dt)
          None => ()
        }
        // @language 只配字符串 @value（#ter39 oracle）：@value 非串（raw 记录
        // Number/Bool 词形）而带 @language → invalid language-tagged value；
        // @value: null 在臂内已置 literal=None，先于本校验丢弃（规范次序）
        if has_language && found.raw is Some(_) {
          return Err(JsonLdError::InvalidValue("invalid language-tagged value"))
        }
        // 值对象位 Included Blocks 挂字面量（#tin05 oracle：保形输出）
        if included_nodes.length() > 0 {
          found.included = Some(included_nodes)
        }
        // 值对象位 @index（#t0036 oracle：字面量条目带 @index）
        match node_index {
          Some(index_value) => found.index = Some(index_value)
          None => ()
        }
        Ok(Some(ExpandedValue::Value(found)))
      }
      None => Ok(None) // @value: null → 整个值对象丢弃
    }
  } else {
    Ok(
      Some(
        ExpandedValue::Node(ExpandedNode::{
          id: node_id,
          types,
          properties,
          reverse_props,
          graph: node_graph,
          included: if included_nodes.length() > 0 {
            Some(included_nodes)
          } else {
            None
          },
          index: node_index,
        }),
      ),
    )
  }
}

///|
impl Expander for StandardExpander with fn expand_element(
  self,
  active : ActiveContext,
  element : JsonValue,
  active_property : String?,
  options : JsonLdOptions,
) -> Result[ExpandedValue?, JsonLdError] {
  match element {
    JsonValue::Object(_) =>
      StandardExpander::expand_object(
        self, active, element, active_property, options,
      )
    JsonValue::Array(items) =>
      StandardExpander::expand_array(
        self, active, items, active_property, options,
      ).map(fn(value) { Some(value) })
    _ => StandardExpander::expand_value(self, active, element, active_property)
  }
}

///|
impl Expander for StandardExpander with fn expand_value(
  _self,
  _active : ActiveContext,
  value : JsonValue,
  _active_property : String?,
) -> Result[ExpandedValue?, JsonLdError] {
  // 标量位（顶层/数组元素）：null 丢弃；字符串/数字/布尔保形
  match value {
    JsonValue::Null => Ok(None)
    JsonValue::String(s) => Ok(Some(literal_of(s, None)))
    JsonValue::Number(nv) =>
      Ok(Some(literal_of("\{nv}", Some(JsonValue::Number(nv)))))
    JsonValue::Bool(flag) =>
      Ok(
        Some(
          literal_of(
            if flag {
              "true"
            } else {
              "false"
            },
            Some(JsonValue::Bool(flag)),
          ),
        ),
      )
    JsonValue::Array(_) | JsonValue::Object(_) =>
      Err(JsonLdError::InvalidValue("expand_value expects a scalar"))
  }
}

///|
impl Expander for StandardExpander with fn expand_array(
  self,
  active : ActiveContext,
  items : Array[JsonValue],
  active_property : String?,
  options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  // 逐元素递归、滤 dropped（1.1 数组滤 null）；元素循环在钩子内（步骤图无环）
  let out : Array[ExpandedValue] = []
  for item in items {
    match
      StandardExpander::expand_element(
        self, active, item, active_property, options,
      ) {
      Ok(Some(v)) => out.push(v)
      Ok(None) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(ExpandedValue::List(out, index=None))
}

///|
/// 内层 term 位展开（容器应用已由外层壳处理——递归调用方一律走此层）
/// term 位展开（①批语义）：对象 → 值对象/节点；数组 → 逐元素递归累加；
/// string → 字面量；number → 字面量（raw 保形）；bool/null → 丢弃（属性位）
impl Expander for StandardExpander with fn expand_term(
  self,
  active : ActiveContext,
  term : String,
  value : JsonValue,
  active_property : String?,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  StandardExpander::expand_term_values(
    self, active, term, value, active_property, options,
  )
}

///|
/// 容器应用壳（C 组——判据③）：@container @list → 元素展开 + List 包裹后
/// 委托内层（包裹仅此一层——元素递归一律走 expand_term_values_inner，防
/// 容器/标量 coercion 互咬重入）。@container @set = 现有摊平即塌缩
/// （no-op 语义，#t0015 oracle），无需专码
fn StandardExpander::expand_term_values(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  value : JsonValue,
  active_property : String?,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  // 容器位查找用**回退前/作用域前**的 context（REC 13.4.3 在主键循环内按节点
  // context 取容器映射）；property-scoped 应用在值展开处（property_value_context）
  let container_kind = match active.terms.get(term) {
    Some(term_definition) => term_definition.container
    None => None
  }
  // graph 容器应用（@graph 容器族——形态表见 todo §J2 开工项）：次级
  // @id/@index = map 形态（键附挂条目）；裸/@set = 逐值包成 graph 节点
  if container_kind is Some(ContainerType::Graph) {
    let graph_secondary = match active.terms.get(term) {
      Some(term_definition) => term_definition.graph_secondary
      None => None
    }
    return StandardExpander::expand_graph_container(
      self, active, term, value, graph_secondary, options,
    )
  }
  if container_kind is Some(ContainerType::List) {
    // 值本身 = list/set 对象 → 拦截器直出，不二次包裹（#t0004 oracle：
    // {"@list": []} under list 容器 → {"@list": []} 单层）
    match value {
      JsonValue::Object(obj_pairs) =>
        if obj_pairs.length() > 0 &&
          (obj_pairs[0].0 is "@list" || obj_pairs[0].0 is "@set") {
          match
            StandardExpander::expand_list_set_object(
              self, active, term, obj_pairs, options,
            ) {
            Ok(Some(vs)) => return Ok(vs)
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        }
      _ => ()
    }
    let items = match value {
      JsonValue::Array(items) => items
      _ => [value]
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
    return Ok([ExpandedValue::List(out, index=None)])
  }
  // @container 映射分支（REC 13.8.3 "container mapping includes @index, @type, or
  // @id and value is a map"）：本批落 @type（type map）+ @index（index map 最小
  // 子集——#tc013 的 fixture 需 index map 侧）；@id 容器随 @id map 批。
  // 值为 map 才走映射分支；其他形态落通用分支（字符串经**隐式 @id type mapping**
  // 成节点引用——#tm017 oracle）
  match container_kind {
    Some(ContainerType::Type) =>
      match value {
        JsonValue::Object(entries) =>
          return StandardExpander::expand_container_map(
            self,
            active,
            term,
            entries,
            ContainerType::Type,
            options,
          )
        _ => ()
      }
    Some(ContainerType::Index) =>
      match value {
        JsonValue::Object(entries) =>
          return StandardExpander::expand_container_map(
            self,
            active,
            term,
            entries,
            ContainerType::Index,
            options,
          )
        _ => ()
      }
    Some(ContainerType::Id) =>
      match value {
        JsonValue::Object(entries) =>
          return StandardExpander::expand_container_map(
            self,
            active,
            term,
            entries,
            ContainerType::Id,
            options,
          )
        _ => ()
      }
    // @container @language（REC 13.8.2 language map）：值为 map 才走语言映射分支
    Some(ContainerType::Language) =>
      match value {
        JsonValue::Object(entries) =>
          return StandardExpander::expand_language_map(
            self, active, term, entries, options,
          )
        _ => ()
      }
    _ => ()
  }
  StandardExpander::expand_term_values_inner(
    self, active, term, value, active_property, options,
  )
}

///|
fn StandardExpander::expand_term_values_inner(
  self : StandardExpander,
  active : ActiveContext,
  term : String,
  value : JsonValue,
  active_property : String?,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue], JsonLdError] {
  // @json 字面量拦截（丁批——REC 13.8.1 @json 值展开）：值原样（JSON 解析
  // 结果）进 @value，datatype = @json 关键字形态（oracle tjs01：输出
  // `"@type": "@json"`）；对象/数组**不作节点展开**（#tjs06/#tjs08 oracle）。
  // canonical 选项只影响序列化词形（JCS/RFC 8785，挂 J3），展开按解析值比对
  let scoped_for_json = match
    StandardExpander::apply_property_scoped_context(self, active, term, options) {
    Ok(context) => context
    Err(e) => return Err(e)
  }
  match scoped_for_json.terms.get(term) {
    Some(term_definition) =>
      match term_definition.datatype {
        Some("@json") => {
          let lit = ExpandedLiteral::{
            value: "",
            datatype: Some("@json"),
            language: None,
            direction: None,
            raw: Some(value),
            index: None,
            included: None,
          }
          return Ok([ExpandedValue::Value(lit)])
        }
        _ => ()
      }
    None => ()
  }
  // property-scoped context（REC 5.1.2 不回退；标量/容器臂共用——丙批/丁批/
  // 原生 coercion）
  let scoped = match
    StandardExpander::apply_property_scoped_context(self, active, term, options) {
    Ok(context) => context
    Err(e) => return Err(e)
  }
  match value {
    JsonValue::Object(_) => {
      // list/set 对象拦截（C 组——判据①；#ter41/#tli01 oracle）
      match value {
        JsonValue::Object(obj_pairs) =>
          match
            StandardExpander::expand_list_set_object(
              self, active, term, obj_pairs, options,
            ) {
            Ok(Some(vs)) => return Ok(vs)
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        _ => ()
      }
      // @language 容器的值检查已由语言映射分支（expand_language_map，REC 13.8.2）
      // 承担：条目值 null 跳过、非串 → invalid language map value（#ter35 oracle：
      // {"en": true} → 非串即错）；非 map 值走通用分支（REC 分支条件要求 map）
      match
        StandardExpander::expand_object(
          self,
          match
            StandardExpander::property_value_context(
              self, active, term, value, options,
            ) {
            Ok(context) => context
            Err(e) => return Err(e)
          },
          value,
          Some(term),
          options,
        ) {
        Ok(Some(v)) => Ok([v])
        Ok(None) => Ok([])
        Err(e) => Err(e)
      }
    }
    JsonValue::Array(items) => {
      let out : Array[ExpandedValue] = []
      for item in items {
        // 数组项走**内层**（REC 5.1.2：容器逻辑只作用于键的值一次；数组项按
        // 元素语义逐项展开——重入容器壳会把映射分支误施于项，实测 #t0040
        // `{"@id": …}` 项被当成 index map 处理 ⇒ 值对象而非节点）
        match
          StandardExpander::expand_term_values_inner(
            self, active, term, item, active_property, options,
          ) {
          Ok(vs) =>
            for v in vs {
              out.push(v)
            }
          Err(e) => return Err(e)
        }
      }
      Ok(out)
    }
    JsonValue::String(sv) => {
      // 标量分支（REC 5.1.2）：**不回退**，只套 property-scoped context
      // （#tc007 oracle：节点自身标量属性仍见 type-scoped 的 coercion）
      // 默认语言/方向解析（丙批——#t0022/#t0018/#tdi01 oracle）：term 成员
      // 三态优先（Set 覆盖 / Null 压制），未声明继承 context 默认（scoped
      // context 链已继承——property-scoped 应用保留默认值）；仅串值注入
      let term_language : String? = match scoped.terms.get(term) {
        Some(term_definition) =>
          match term_definition.language_mapping {
            Some(LanguageMember::Set(lang)) => Some(lang)
            Some(LanguageMember::Null) => None
            None => scoped.default_language
          }
        None => scoped.default_language
      }
      let term_direction : String? = match scoped.terms.get(term) {
        Some(term_definition) =>
          match term_definition.direction_mapping {
            Some(LanguageMember::Set(dir)) => Some(dir)
            Some(LanguageMember::Null) => None
            None => scoped.default_direction
          }
        None => scoped.default_direction
      }
      // coercion 应用（⑤批 A 组——判据②）：type mapping 三形态只转**串值**
      // （number/bool 不转，#t0088 oracle）；形态 B "@id" = document-relative、
      // 形态 C "@vocab" = vocab 位、形态 D = 显式 datatype 值对象
      match scoped.terms.get(term) {
        Some(term_definition) =>
          match term_definition.datatype {
            Some(coercion) =>
              if coercion is "@none" {
                // 显式无 coercion（#ttn01——@none 串值原样，语言/方向仍随 term）
                let lit = ExpandedLiteral::{
                  value: sv,
                  datatype: None,
                  language: term_language,
                  direction: term_direction,
                  raw: None,
                  index: None,
                  included: None,
                }
                Ok([ExpandedValue::Value(lit)])
              } else {
                let coerced : Result[ExpandedValue, JsonLdError] = if coercion
                  is "@id" {
                  match IriExpander::expand_iri(self, scoped, sv, true, false) {
                    Ok(iri) =>
                      Ok(
                        ExpandedValue::Node(ExpandedNode::{
                          id: Some(iri),
                          types: [],
                          properties: [],
                          reverse_props: [],
                          graph: None,
                          included: None,
                          index: None,
                        }),
                      )
                    Err(e) => Err(e)
                  }
                } else if coercion is "@vocab" {
                  // @vocab coercion 构造点（#t0057 oracle：vocab miss 后落
                  // document-relative 位——base 解析）
                  match IriExpander::expand_iri(self, scoped, sv, true, true) {
                    Ok(iri) =>
                      Ok(
                        ExpandedValue::Node(ExpandedNode::{
                          id: Some(iri),
                          types: [],
                          properties: [],
                          reverse_props: [],
                          graph: None,
                          included: None,
                          index: None,
                        }),
                      )
                    Err(e) => Err(e)
                  }
                } else {
                  Ok(
                    ExpandedValue::Value(ExpandedLiteral::{
                      value: sv,
                      datatype: Some(coercion),
                      language: None,
                      direction: None,
                      raw: None,
                      index: None,
                      included: None,
                    }),
                  )
                }
                match coerced {
                  Ok(v) => Ok([v])
                  Err(e) => Err(e)
                }
              }
            None => {
              let lit = ExpandedLiteral::{
                value: sv,
                datatype: None,
                language: term_language,
                direction: term_direction,
                raw: None,
                index: None,
                included: None,
              }
              Ok([ExpandedValue::Value(lit)])
            }
          }
        None => {
          let lit = ExpandedLiteral::{
            value: sv,
            datatype: None,
            language: term_language,
            direction: term_direction,
            raw: None,
            index: None,
            included: None,
          }
          Ok([ExpandedValue::Value(lit)])
        }
      }
    }
    JsonValue::Number(nv) => {
      // 原生值 coercion（#t0031/#t0061 oracle）：datatype 映射（非 @id/@vocab/
      // @json 形态）⇒ {@value, @type: dt}；@id/@vocab coercion 不转原生值
      //（#t0088 同族）
      let dt = match scoped.terms.get(term) {
        Some(term_definition) => term_definition.datatype
        None => None
      }
      let lit = match dt {
        Some(coercion) =>
          // @none 同族不转原生值（#ttn01——数/布尔 raw 保形无 @type）
          if coercion is ("@id" | "@vocab" | "@json" | "@none") {
            ExpandedLiteral::{
              value: "\{nv}",
              datatype: None,
              language: None,
              direction: None,
              raw: Some(JsonValue::Number(nv)),
              index: None,
              included: None,
            }
          } else {
            ExpandedLiteral::{
              value: "\{nv}",
              datatype: Some(coercion),
              language: None,
              direction: None,
              raw: Some(JsonValue::Number(nv)),
              index: None,
              included: None,
            }
          }
        None =>
          ExpandedLiteral::{
            value: "\{nv}",
            datatype: None,
            language: None,
            direction: None,
            raw: Some(JsonValue::Number(nv)),
            index: None,
            included: None,
          }
      }
      Ok([ExpandedValue::Value(lit)])
    }
    // 属性位布尔 = @value 字面量保形（#t0088 oracle：true/false 保留）；
    // null 丢弃（1.1）
    JsonValue::Bool(bv) => {
      let dt = match scoped.terms.get(term) {
        Some(term_definition) => term_definition.datatype
        None => None
      }
      let lit = match dt {
        Some(coercion) =>
          // @none 同族不转原生值（#ttn01 同上）
          if coercion is ("@id" | "@vocab" | "@none") {
            // @id/@vocab coercion 不转原生值（#t0088 同族）
            ExpandedLiteral::{
              value: "\{bv}",
              datatype: None,
              language: None,
              direction: None,
              raw: Some(JsonValue::Bool(bv)),
              index: None,
              included: None,
            }
          } else {
            ExpandedLiteral::{
              value: "\{bv}",
              datatype: Some(coercion),
              language: None,
              direction: None,
              raw: Some(JsonValue::Bool(bv)),
              index: None,
              included: None,
            }
          }
        None =>
          ExpandedLiteral::{
            value: "\{bv}",
            datatype: None,
            language: None,
            direction: None,
            raw: Some(JsonValue::Bool(bv)),
            index: None,
            included: None,
          }
      }
      Ok([ExpandedValue::Value(lit)])
    }
    JsonValue::Null => Ok([])
  }
}

///|
impl Expander for StandardExpander with fn postprocess_value(
  _self,
  _active : ActiveContext,
  value : ExpandedValue,
) -> Result[ExpandedValue, JsonLdError] {
  // 值对象归一：空语言/空方向清除（语义为无标注）；xsd 派生挂 toRDF 面
  match value {
    ExpandedValue::Value(literal) => {
      match literal.language {
        Some(lang) if lang is "" => literal.language = None
        _ => ()
      }
      match literal.direction {
        Some(dir) if dir is "" => literal.direction = None
        _ => ()
      }
      Ok(ExpandedValue::Value(literal))
    }
    other => Ok(other)
  }
}

///|
impl Expander for StandardExpander with fn set_language(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("set_language pending"))
}

///|
impl Expander for StandardExpander with fn set_direction(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("set_direction pending"))
}

///|
impl Expander for StandardExpander with fn expand_list(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_list pending"))
}

///|
impl Expander for StandardExpander with fn expand_set(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_set pending"))
}

///|
impl Expander for StandardExpander with fn expand_graph(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_graph pending"))
}

///|
impl Expander for StandardExpander with fn expand_reverse(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_reverse pending"))
}

///|
impl Expander for StandardExpander with fn expand_nest(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_nest pending"))
}

///|
impl Expander for StandardExpander with fn expand_included(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
  _active_property : String?,
  _options : JsonLdOptions,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("expand_included pending"))
}

///|
impl Expander for StandardExpander with fn set_index(
  _self,
  _active : ActiveContext,
  _value : JsonValue,
) -> Result[ExpandedValue, JsonLdError] {
  Err(JsonLdError::Unsupported("set_index pending"))
}

///|
/// frameExpansion 性质位对象值保形分支结果
priv enum FramePropAction {
  FramePropDrop
  FramePropUnhandled
  FramePropPushed
}

///|
/// frameExpansion 性质位对象值保形（@default/@list/pattern）：Drop=不可展开键
/// 丢弃；Unhandled=交常规路径（含 @value 值对象）；Pushed=已写入 properties。
fn StandardExpander::expand_object_frame_property(
  self : StandardExpander,
  current : ActiveContext,
  expanded_key : String,
  raw : JsonValue,
  active_property : String?,
  options : JsonLdOptions,
  properties : Array[(String, Array[ExpandedValue])],
) -> Result[FramePropAction, JsonLdError] {
  match raw {
    JsonValue::Object(value_pairs) => {
      if !(is_valid_absolute_iri(expanded_key) || is_bnode_label(expanded_key)) {
        return Ok(FramePropDrop)
      }
      let mut has_value_key = false
      let mut has_default_key = false
      let default_raw : Array[JsonValue] = []
      for vp in value_pairs {
        if vp.0 is "@value" {
          has_value_key = true
        }
        if vp.0 is "@default" {
          has_default_key = true
          match vp.1 {
            JsonValue::Array(items) =>
              for item in items {
                default_raw.push(item)
              }
            single => default_raw.push(single)
          }
        }
      }
      if has_value_key {
        return Ok(FramePropUnhandled)
      }
      if has_default_key {
        let default_values : Array[ExpandedValue] = []
        for raw_item in default_raw {
          match self.frame_preserve_default(current, raw_item, options) {
            Ok(values) =>
              for v in values {
                default_values.push(v)
              }
            Err(e) => return Err(e)
          }
        }
        properties.push(
          (
            expanded_key,
            [
              ExpandedValue::Node({
                id: None,
                types: [],
                properties: [("@default", default_values)],
                reverse_props: [],
                graph: None,
                included: None,
                index: None,
              }),
            ],
          ),
        )
        return Ok(FramePropPushed)
      }
      let mut list_raw : JsonValue? = None
      for vp in value_pairs {
        if vp.0 is "@list" {
          list_raw = Some(vp.1)
        }
      }
      match list_raw {
        Some(raw_items) => {
          let items = match raw_items {
            JsonValue::Array(items) => items
            single => [single]
          }
          let list_pattern_items : Array[ExpandedValue] = []
          for item in items {
            match
              StandardExpander::expand_element(
                self, current, item, active_property, options,
              ) {
              Ok(Some(one)) => list_pattern_items.push(one)
              Ok(None) => ()
              Err(e) => return Err(e)
            }
          }
          properties.push(
            (
              expanded_key,
              [ExpandedValue::List(list_pattern_items, index=None)],
            ),
          )
          return Ok(FramePropPushed)
        }
        None => ()
      }
      let pattern_value = match
        StandardExpander::expand_element(
          self, current, raw, active_property, options,
        ) {
        Ok(Some(ExpandedValue::Node(pattern_node))) => pattern_node
        Err(e) => return Err(e)
        Ok(_) => {
          let fresh : ExpandedNode = {
            id: None,
            types: [],
            properties: [],
            reverse_props: [],
            graph: None,
            included: None,
            index: None,
          }
          fresh
        }
      }
      properties.push((expanded_key, [ExpandedValue::Node(pattern_value)]))
      Ok(FramePropPushed)
    }
    _ => Ok(FramePropUnhandled)
  }
}

///|
/// @id 关键字臂结果
priv enum IdArmOutcome {
  IdSet(String?)
  IdPushed
}

///|
fn StandardExpander::expand_object_id_arm(
  self : StandardExpander,
  current : ActiveContext,
  is_value_object : Bool,
  raw : JsonValue,
  options : JsonLdOptions,
  properties : Array[(String, Array[ExpandedValue])],
) -> Result[IdArmOutcome, JsonLdError] {
  if is_value_object {
    return Err(JsonLdError::InvalidValue("invalid value object"))
  }
  match raw {
    JsonValue::String(iri) =>
      match IriExpander::expand_iri(self, current, iri, true, false) {
        Ok(expanded) =>
          if has_keyword_form(expanded) && !is_keyword(expanded) {
            Ok(IdSet(Some(EXPLICIT_NULL_ID)))
          } else {
            Ok(IdSet(Some(expanded)))
          }
        Err(e) => Err(e)
      }
    _ =>
      if options.frame_expansion {
        let id_patterns : Array[ExpandedValue] = []
        match raw {
          JsonValue::Array(items) =>
            for item in items {
              match item {
                JsonValue::String(iri) =>
                  if is_bnode_label(iri) {
                    return Err(
                      JsonLdError::InvalidValue(
                        "invalid frame: @id must not include a blank node identifier",
                      ),
                    )
                  } else {
                    match
                      IriExpander::expand_iri(self, current, iri, true, false) {
                      Ok(expanded) =>
                        id_patterns.push(literal_of(expanded, None))
                      Err(e) => return Err(e)
                    }
                  }
                JsonValue::Object(_) =>
                  id_patterns.push(ExpandedValue::Node(frame_empty_pattern()))
                _ => ()
              }
            }
          JsonValue::Object(_) =>
            id_patterns.push(ExpandedValue::Node(frame_empty_pattern()))
          _ => ()
        }
        properties.push(("@id", id_patterns))
        Ok(IdPushed)
      } else {
        Err(JsonLdError::InvalidValue("@id value must be a string"))
      }
  }
}

///|
/// frameExpansion @type 位 pattern 保形（非 pattern 形返回 None 走常规臂）
fn StandardExpander::frame_type_patterns(
  self : StandardExpander,
  active : ActiveContext,
  raw : JsonValue,
) -> Result[Array[ExpandedValue]?, JsonLdError] {
  let pattern_form = match raw {
    JsonValue::Array(_) => true
    JsonValue::Object(_) => true
    _ => false
  }
  if !pattern_form {
    return Ok(None)
  }
  let type_patterns : Array[ExpandedValue] = []
  match raw {
    JsonValue::Array(items) =>
      for item in items {
        match item {
          JsonValue::String(t) =>
            if is_bnode_label(t) {
              return Err(
                JsonLdError::InvalidValue(
                  "invalid frame: @type must not include a blank node identifier",
                ),
              )
            } else {
              match IriExpander::expand_iri(self, active, t, true, true) {
                Ok(expanded) => type_patterns.push(literal_of(expanded, None))
                Err(e) => return Err(e)
              }
            }
          JsonValue::Object(default_pairs) => {
            let expanded_default = self.expand_type_default_object(
              active, default_pairs,
            )
            type_patterns.push(expanded_default)
          }
          _ => ()
        }
      }
    JsonValue::Object(default_pairs) => {
      let expanded_default = self.expand_type_default_object(
        active, default_pairs,
      )
      type_patterns.push(expanded_default)
    }
    _ => ()
  }
  Ok(Some(type_patterns))
}

///|
/// @value 关键字臂（返回更新后的 literal；None = @value:null 丢弃）
fn StandardExpander::expand_object_value_arm(
  self : StandardExpander,
  current : ActiveContext,
  pairs : Array[(String, JsonValue)],
  raw : JsonValue,
  literal : ExpandedLiteral?,
) -> Result[ExpandedLiteral?, JsonLdError] {
  match raw {
    JsonValue::Null =>
      if StandardExpander::is_json_value_object(self, current, pairs) {
        Ok(
          Some(ExpandedLiteral::{
            value: "",
            datatype: Some("@json"),
            language: None,
            direction: None,
            raw: Some(JsonValue::Null),
            index: None,
            included: None,
          }),
        )
      } else {
        Ok(None)
      }
    JsonValue::String(sv) =>
      Ok(
        Some(
          match literal {
            Some(existing) => {
              existing.value = sv
              existing
            }
            None =>
              ExpandedLiteral::{
                value: sv,
                datatype: None,
                language: None,
                direction: None,
                raw: None,
                index: None,
                included: None,
              }
          },
        ),
      )
    JsonValue::Number(nv) =>
      Ok(
        Some(
          match literal {
            Some(existing) => {
              existing.value = "\{nv}"
              existing.raw = Some(JsonValue::Number(nv))
              existing
            }
            None =>
              ExpandedLiteral::{
                value: "\{nv}",
                datatype: None,
                language: None,
                direction: None,
                raw: Some(JsonValue::Number(nv)),
                index: None,
                included: None,
              }
          },
        ),
      )
    JsonValue::Bool(bv) =>
      Ok(
        Some(
          match literal {
            Some(existing) => {
              existing.value = "\{bv}"
              existing.raw = Some(JsonValue::Bool(bv))
              existing
            }
            None =>
              ExpandedLiteral::{
                value: "\{bv}",
                datatype: None,
                language: None,
                direction: None,
                raw: Some(JsonValue::Bool(bv)),
                index: None,
                included: None,
              }
          },
        ),
      )
    JsonValue::Array(_) | JsonValue::Object(_) =>
      if StandardExpander::is_json_value_object(self, current, pairs) {
        Ok(
          Some(ExpandedLiteral::{
            value: "",
            datatype: Some("@json"),
            language: None,
            direction: None,
            raw: Some(raw),
            index: None,
            included: None,
          }),
        )
      } else {
        Err(
          JsonLdError::InvalidValue(
            "@value must be string, number, boolean or null",
          ),
        )
      }
  }
}

///|
/// @reverse 节点位关键字臂
fn StandardExpander::expand_object_reverse_arm(
  self : StandardExpander,
  current : ActiveContext,
  raw : JsonValue,
  options : JsonLdOptions,
  properties : Array[(String, Array[ExpandedValue])],
  reverse_props : Array[(String, Array[ExpandedValue])],
) -> Result[Unit, JsonLdError] {
  match raw {
    JsonValue::Object(rev_pairs) =>
      for rev_pair in rev_pairs {
        if rev_pair.0.get_char(0) is Some('@') {
          return Err(JsonLdError::InvalidValue("invalid reverse property map"))
        }
        let rev_key = match
          IriExpander::expand_iri(self, current, rev_pair.0, false, true) {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        if !is_valid_absolute_iri(rev_key) {
          continue
        }
        match
          StandardExpander::expand_term_values_inner(
            self,
            current,
            rev_pair.0,
            rev_pair.1,
            Some(rev_pair.0),
            options,
          ) {
          Ok(vs) => {
            if options.frame_expansion && vs.is_empty() {
              reverse_props.push(
                (rev_key, [ExpandedValue::Node(frame_empty_pattern())]),
              )
              continue
            }
            for v in vs {
              match v {
                ExpandedValue::List(_) | ExpandedValue::Value(_) =>
                  return Err(
                    JsonLdError::InvalidValue("invalid reverse property value"),
                  )
                _ => ()
              }
            }
            let mut double_reversed : String? = None
            match current.terms.get(rev_pair.0) {
              Some(term_definition) =>
                match term_definition.reverse {
                  Some(rev) => double_reversed = Some(rev)
                  None => ()
                }
              None => ()
            }
            match double_reversed {
              Some(rev) => properties.push((rev, vs))
              None => reverse_props.push((rev_key, vs))
            }
          }
          Err(e) => return Err(e)
        }
      }
    _ => return Err(JsonLdError::InvalidValue("invalid @reverse value"))
  }
  Ok(())
}

///|
/// @graph 节点位关键字臂（None = @graph:null 无更新）
fn StandardExpander::expand_object_graph_arm(
  self : StandardExpander,
  current : ActiveContext,
  raw : JsonValue,
  options : JsonLdOptions,
) -> Result[Array[ExpandedValue]?, JsonLdError] {
  match raw {
    JsonValue::Array(items) => {
      let collected : Array[ExpandedValue] = []
      for item in items {
        match
          StandardExpander::append_collection_item(
            self, current, item, options, collected,
          ) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      Ok(Some(collected))
    }
    JsonValue::Object(_) => {
      let collected : Array[ExpandedValue] = []
      match
        StandardExpander::append_collection_item(
          self, current, raw, options, collected,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      Ok(Some(collected))
    }
    JsonValue::Null => Ok(None)
    _ => Err(JsonLdError::InvalidValue("invalid @graph value"))
  }
}

///|
/// @included 延后展开（收集臂已拒非对象条目）
fn StandardExpander::expand_included_entries(
  self : StandardExpander,
  current : ActiveContext,
  included_values : Array[JsonValue],
  included_nodes : Array[ExpandedNode],
  options : JsonLdOptions,
) -> Result[Unit, JsonLdError] {
  for included_entry in included_values {
    let entry_pairs = match included_entry {
      JsonValue::Object(ps) => ps
      _ => return Err(JsonLdError::InvalidValue("invalid @included value"))
    }
    for entry_pair in entry_pairs {
      if entry_pair.0 is ("@value" | "@list") {
        return Err(JsonLdError::InvalidValue("invalid @included value"))
      }
    }
    let included_context = if current.previous is Some(_) &&
      !StandardExpander::is_value_or_id_shaped(self, current, included_entry) {
      StandardExpander::revert_previous(current)
    } else {
      current
    }
    match
      StandardExpander::expand_object(
        self,
        included_context,
        included_entry,
        None,
        options,
      ) {
      Ok(Some(ExpandedValue::Node(included_node))) =>
        included_nodes.push(included_node)
      Ok(None) => ()
      Ok(Some(_)) =>
        return Err(JsonLdError::InvalidValue("invalid @included value"))
      Err(e) => return Err(e)
    }
  }
  Ok(())
}
