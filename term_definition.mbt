///|
/// term 定义处理（REC 4.2.2）：展开形 term 定义 / 关键字定义 / 保护位与重定义校验

///|
/// term 名是否触发一致性检查（REC 4.2.2 @id 臂）：term 名含冒号（非首位、
/// 非末位）或含斜杠（任意位置）——此形态的 term 名本身是一次 IRI 引用，
/// 它自身的展开必须与 IRI 映射一致
fn term_name_has_colon_or_slash(term_name : String) -> Bool {
  let length = term_name.length()
  match colon_index(term_name) {
    Some(at) => if at > 0 && at < length - 1 { return true }
    None => ()
  }
  term_name.contains("/")
}

///|
/// term 名一致性检查（REC 4.2.2 @id 臂 "must be consistent" 条）：term 名的
/// IRI 展开 == 该 term 的 IRI 映射；不符 → invalid IRI mapping。**1.0 模式不做
/// 检查**（#t0026 oracle：1.0 同输入正例）。两个 oracle：
/// #ter43（负·1.1）——长名 rdf:type 别名 @type：1.1 非法 / 1.0 合法；
/// #ter44（负·1.1）——compact 形 term 名映射到别处（v:term → v:somethingElse）
fn StandardExpander::check_term_name_consistency(
  self : StandardExpander,
  building : ActiveContext,
  term_name : String,
  iri_mapping : String,
  options : JsonLdOptions,
) -> Result[Unit, JsonLdError] {
  if options.processing_mode is JsonLd10 {
    return Ok(())
  }
  if !term_name_has_colon_or_slash(term_name) {
    return Ok(())
  }
  match IriExpander::expand_iri(self, building, term_name, false, true) {
    Ok(self_expanded) =>
      if self_expanded == iri_mapping {
        Ok(())
      } else {
        Err(JsonLdError::InvalidIri("invalid IRI mapping"))
      }
    Err(e) => Err(e)
  }
}

///|
/// 扩展 term 定义（对象形态，⑤批 A 组——判据①）：@id 位 = vocab 展开（自映射
/// 排除旧定义——#t0071 oracle）；@type 位 = 三形态 type mapping（"@id"/"@vocab"/
/// 绝对 IRI——#t0011/#t0054/#t0007 oracle）；@container/@language/@prefix/@nest
/// 验证（⑤后半——#tem01/#ter21/#tes01/#tes02/#ter22/#ter53/#ten05 oracle）；
/// @context 位 = 属性作用域 context（scoped-context 批：定义期校验 + 存留，
/// #tc032/#tc033 oracle）。关键字 term 必须自映射（#tec02 oracle：
/// keyword redefinition；#t0026 oracle：{"@id":"@type","@type":"@id"} 合法）
fn StandardExpander::process_expanded_term_definition(
  _self : StandardExpander,
  new_terms : Map[String, TermDefinition],
  base : String?,
  vocab : String?,
  protected_default : Bool,
  flags : ContextFlags,
  options : JsonLdOptions,
  term_name : String,
  td_pairs : Array[(String, JsonValue)],
) -> Result[Unit, JsonLdError] {
  let mut td_iri : String? = None
  let mut td_datatype : String? = None
  let mut td_container : ContainerType? = None
  let mut td_reverse : String? = None
  let mut td_graph_secondary : ContainerType? = None
  let mut td_graph_set = false
  let mut td_container_set = false
  let mut td_prefix = false
  let mut td_nest : String? = None
  let mut td_is_prefix : Bool? = None
  // 简单形态位：本函数只接 map 形 td（简单 string 形在调用方单独臂）——
  // REC 4.2.2 缺省 @prefix=false 只挂 map 形（#tp001 oracle 面）
  let td_simple = false
  let mut td_language : LanguageMember? = None
  let mut td_direction : LanguageMember? = None
  let mut td_local_context : JsonValue? = None
  // {"@id": null} 显式空映射（scoped-context 批）：区别于"无 @id 键"——
  // 不落 vocab 兜底，term 保留但 IRI 映射为 null（展开期该键丢弃）
  let mut td_id_null = false
  // td 级 @protected 覆盖上下文级默认（REC 4.2.2 步 10；非布尔 → invalid
  // @protected value、1.0 → invalid term definition）
  let mut td_protected = protected_default
  // 容器含 @type 标记（REC 4.2.2：container mapping includes @type 时——
  // 缺省 type mapping = @id，且只允许 @id/@vocab；#tm017/#tm018/#tm020 oracle）
  let mut td_container_has_type = false
  // 容器含 @index 标记（REC 4.2.2：@index mapping 的适用前提）
  let mut td_container_has_index = false
  // 索引映射（容器含 @index 且 index key ≠ @index 时，索引键写成属性——#tpi06~10）
  let mut td_index_mapping : String? = None
  for td_pair in td_pairs {
    match td_pair.0 {
      "@id" =>
        match td_pair.1 {
          // {"@id": null}：term 保留、无 IRI 映射（REC 4.2.2 @id 臂）
          JsonValue::Null => td_id_null = true
          JsonValue::String(iri) => {
            // 循环检测（⑤后半——#ter10 oracle）：值 = compact 形且 prefix =
            // 自身 term → cyclic IRI mapping
            if is_self_prefix_compact(iri, term_name) {
              return Err(JsonLdError::InvalidContext("cyclic IRI mapping"))
            }
            // 自映射排除（#t0071 oracle：重定义 @id = 自身时旧定义不查表）
            let lookup_terms = if iri == term_name {
              terms_without(new_terms, term_name)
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
            match IriExpander::expand_iri(_self, building, iri, false, true) {
              Ok(k) => {
                // @context 别名禁（#ter19 oracle：@id 映射 @context →
                // invalid keyword alias）
                if k is "@context" {
                  return Err(
                    JsonLdError::InvalidContext("invalid keyword alias"),
                  )
                }
                // keyword 形态非真关键字 → **整个定义放弃**（REC 4.2.2 @id 臂明文：
                // "If the value associated with the @id entry is not a keyword, but
                // has the form of a keyword, **return**; processors SHOULD generate
                // a warning"——不是"继续走到无 @id 兜底"）。#t0120 oracle：term 无定义
                // ⇒ 键回落 vocab 拼接（属性 = vocab/ignoreMe）
                if has_keyword_form(k) && !is_keyword(k) {
                  return Ok(())
                }
                td_iri = Some(k)
                // term 名一致性检查（REC 4.2.2 @id 臂；#ter43 负例 oracle /
                // #t0026 正例 oracle——1.0 无此检查）
                match
                  StandardExpander::check_term_name_consistency(
                    _self, building, term_name, k, options,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
                // td_iri 由前述条件写入（keyword 形态非真关键字 → 保持 None）
              }
              Err(e) => return Err(e)
            }
          }
          _ => return Err(JsonLdError::InvalidContext("@id must be a string"))
        }
      "@type" =>
        match td_pair.1 {
          JsonValue::String(t) =>
            // "@none"（ttn02 批——REC 1.1）：显式**无 coercion**——串/数/布尓
            // 全按无 datatype 值对象走、@id 形照旧节点引用（tn02-out oracle：
            // "string"→{@value}、true→{@value:true}、{"@id"}→节点引用）。1.0
            // 模式无此关键字 → invalid type mapping。下游与 td_datatype=None
            // 同路——datatype 位存 None
            if t is "@none" {
              if options.processing_mode is JsonLd10 {
                return Err(JsonLdError::InvalidContext("invalid type mapping"))
              }
              // keyword 形标记（None 与「无 @type」双义的解；消费位
              // 按形接闸：coercion 短路/object_fit 放行/bare 早退跳过）
              td_datatype = Some("@none")
            } else {
              // 关键字形态原样（"@id"/"@vocab"/"@json"——丁批）；其余 vocab 展开
              let expanded = if t is ("@id" | "@vocab" | "@json") {
                t
              } else {
                let building = ActiveContext::{
                  base,
                  vocab,
                  terms: new_terms,
                  previous: None,
                  default_language: None,
                  default_direction: None,
                  compact_by_iri: None,
                  compact_reverse: None,
                  compact_prefixes: None,
                }
                match IriExpander::expand_iri(_self, building, t, false, true) {
                  Ok(k) => k
                  Err(e) => return Err(e)
                }
              }
              // type mapping 只收关键字形态（@id/@vocab/@json——丁批）或绝对
              // IRI；无 vocab 时 **curie 形**（含冒号）相对形原样收留
              //（#tc024 oracle——"ex:Number" 前缀未定义，与值 datatype 同串
              // 对上）；路径相对形拒（#ter23 oracle——"relative/iri" 无冒号
              // invalid）；空节点标号恒拒（#ter13 oracle——"_:not-an-iri"）
              if !(expanded is ("@id" | "@vocab" | "@json" | "@none") ||
                is_valid_absolute_iri(expanded) ||
                (
                  vocab is None &&
                  expanded == t &&
                  t.contains(":") &&
                  !t.has_prefix("_:")
                )) {
                return Err(JsonLdError::InvalidContext("invalid type mapping"))
              }
              td_datatype = Some(expanded)
            }
          _ => return Err(JsonLdError::InvalidContext("@type must be a string"))
        }
      "@container" =>
        // 容器映射验证（⑤后半——#tem01/#ter21/#tes01/#tes02 oracle）：
        // 串值按模式白名单、数组仅 1.1 图组合
        match validate_container_value(td_pair.1, options) {
          Ok(_) => {
            // 存 List/Set/Language/Type 四态（@type 批——type map 应用依赖 Type）；
            // @id/@graph 容器应用暂存 None
            match td_pair.1 {
              JsonValue::String("@language") =>
                td_container = Some(ContainerType::Language)
              JsonValue::String("@list") =>
                td_container = Some(ContainerType::List)
              JsonValue::String("@set") =>
                td_container = Some(ContainerType::Set)
              JsonValue::String("@type") =>
                td_container = Some(ContainerType::Type)
              JsonValue::String("@index") =>
                td_container = Some(ContainerType::Index)
              JsonValue::String("@id") => td_container = Some(ContainerType::Id)
              JsonValue::String("@graph") =>
                td_container = Some(ContainerType::Graph)
              JsonValue::Array(combo_items) => {
                // graph 组合（[@graph, @id|@index|@set]——graph 容器族）：
                // container=Graph + 次级存 graph_secondary
                let mut has_graph = false
                let mut secondary : ContainerType? = None
                for combo in combo_items {
                  match combo {
                    JsonValue::String("@graph") => has_graph = true
                    JsonValue::String("@id") =>
                      secondary = Some(ContainerType::Id)
                    JsonValue::String("@index") =>
                      secondary = Some(ContainerType::Index)
                    // @set 不占次级但置保形位（展开形态与裸 @graph 同
                    // ——#t0080；压缩侧出形分叉靠 graph_set——#t0078/#t0109）
                    JsonValue::String("@set") => td_graph_set = true
                    _ => ()
                  }
                }
                let mut combo_key : ContainerType? = None
                for combo in combo_items {
                  match combo {
                    JsonValue::String("@id") =>
                      if combo_key is None {
                        combo_key = Some(ContainerType::Id)
                      }
                    JsonValue::String("@type") =>
                      if combo_key is None {
                        combo_key = Some(ContainerType::Type)
                      }
                    JsonValue::String("@language") =>
                      if combo_key is None {
                        combo_key = Some(ContainerType::Language)
                      }
                    JsonValue::String("@index") =>
                      if combo_key is None {
                        combo_key = Some(ContainerType::Index)
                      }
                    _ => ()
                  }
                }
                if has_graph {
                  td_container = Some(ContainerType::Graph)
                  td_graph_secondary = secondary
                } else if td_graph_set && combo_key is Some(_) {
                  // @set 并容（[#@id|@type|@language|@index, @set]——#ts002）：
                  // container = 主键态 + container_set 保形位（map 发射保数组）
                  td_container = combo_key
                  td_container_set = true
                } else if combo_items.length() == 1 {
                  // 单元素数组容器 = 裸形等价（#ts001 oracle——["@list"]
                  // 等价 "@list"；REC 1.1 数组形逐值处理）
                  match combo_items[0] {
                    JsonValue::String("@list") =>
                      td_container = Some(ContainerType::List)
                    JsonValue::String("@set") =>
                      td_container = Some(ContainerType::Set)
                    JsonValue::String("@language") =>
                      td_container = Some(ContainerType::Language)
                    JsonValue::String("@type") =>
                      td_container = Some(ContainerType::Type)
                    JsonValue::String("@index") =>
                      td_container = Some(ContainerType::Index)
                    JsonValue::String("@id") =>
                      td_container = Some(ContainerType::Id)
                    _ => ()
                  }
                }
              }
              _ => ()
            }
            // 容器含 @type 的原始形态标记（数组形态亦算——REC 4.2.2 隐式 type
            // mapping 规则按"container mapping includes @type"判，非按存储态）
            match td_pair.1 {
              JsonValue::String("@type") => td_container_has_type = true
              JsonValue::String("@index") => td_container_has_index = true
              JsonValue::Array(items) =>
                for item in items {
                  match item {
                    JsonValue::String("@type") => td_container_has_type = true
                    JsonValue::String("@index") => td_container_has_index = true
                    _ => ()
                  }
                }
              _ => ()
            }
          }
          Err(e) => return Err(e)
        }
      "@language" =>
        // 语言映射（丙批应用化——#ter22 验证保留：非串 → invalid language
        // mapping；null = 显式压制默认语言）
        match td_pair.1 {
          JsonValue::String(lang) =>
            td_language = Some(LanguageMember::Set(lang))
          JsonValue::Null => td_language = Some(LanguageMember::Null)
          _ =>
            return Err(JsonLdError::InvalidContext("invalid language mapping"))
        }
      "@direction" =>
        // 方向映射（丙批——#tdi01/#tdi04~#tdi07 oracle）：ltr/rtl 或 null
        // 压制；非法值 → invalid base direction
        match td_pair.1 {
          JsonValue::String(dir) =>
            if dir is ("ltr" | "rtl") {
              td_direction = Some(LanguageMember::Set(dir))
            } else {
              return Err(JsonLdError::InvalidContext("invalid base direction"))
            }
          JsonValue::Null => td_direction = Some(LanguageMember::Null)
          _ => return Err(JsonLdError::InvalidContext("invalid base direction"))
        }
      "@prefix" => {
        // 前缀标记验证（⑤后半——#ter53 oracle）：须布尔；true 记录供
        // keyword 别名组合禁（#tpr33）。1.0 门 + 冒号名禁（#tep07/#tep09
        // oracle——@prefix 系 1.1 特性；带 ":" 的 term 名 + @prefix:true =
        // invalid term definition）
        if options.processing_mode is JsonLd10 {
          return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
        match td_pair.1 {
          JsonValue::Bool(flag) => {
            if flag && term_name.contains(":") {
              return Err(JsonLdError::InvalidContext("invalid term definition"))
            }
            td_prefix = flag
            td_is_prefix = Some(flag)
          }
          _ => return Err(JsonLdError::InvalidContext("invalid @prefix value"))
        }
      }
      "@nest" => {
        // nest 验证（⑤后半——#ten05 oracle）：须串且关键字位仅 "@nest"。
        // 1.0 门（#tep10 oracle——@nest 系 1.1 特性，invalid term definition）；
        // 非关键字值须为已定义 term 且展开 = @nest（#ten01 oracle——"unknown"
        // 未定义 = invalid @nest value）
        if options.processing_mode is JsonLd10 {
          return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
        match td_pair.1 {
          JsonValue::String(nest_term) => {
            let keyword_named = nest_term.get_char(0) is Some('@')
            if keyword_named {
              if nest_term != "@nest" {
                return Err(JsonLdError::InvalidContext("invalid @nest value"))
              }
            } else {
              // 非关键字别名：须为在册 term 且 iri = @nest（本 context 已处理
              // 面——#ten01 负例无此 term 即红；跨 context 别名挂 deferred 细研）
              let mut alias_ok = false
              match new_terms.get(nest_term) {
                Some(alias_td) =>
                  match alias_td.iri {
                    Some("@nest") => alias_ok = true
                    _ => ()
                  }
                None => ()
              }
              if !alias_ok {
                return Err(JsonLdError::InvalidContext("invalid @nest value"))
              }
            }
            td_nest = Some(nest_term)
          }
          _ => return Err(JsonLdError::InvalidContext("invalid @nest value"))
        }
      }
      "@context" => {
        // 属性作用域 context（scoped-context 批——REC 4.2.2 @context 臂）：
        // 1.0 模式禁（invalid term definition）；1.1 模式在**定义期**调用
        // Context Processing 校验——结果丢弃（REC 注记），任何错误 → invalid
        // scoped context（#tc032/#tc033 oracle：未被使用的嵌入 context 仍须
        // 检查）。校验通过则存 local_context，展开期在该 term 的值展开前再
        // 处理套用（apply_property_scoped_context）
        if options.processing_mode is JsonLd10 {
          return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
        let building = ActiveContext::{
          base,
          vocab,
          terms: new_terms,
          previous: None,
          default_language: None,
          default_direction: None,
          compact_by_iri: None,
          compact_reverse: None,
          compact_prefixes: None,
        }
        match
          ContextProcessor::process_context(
            _self,
            building,
            td_pair.1,
            // REC 4.2.2 步 21.3：override protected=true、remote contexts 传
            // **现链**（string 臂递归从不原地改链——新建数组追加，引用共享即
            // 副本语义）、validate_scoped=false（链上已有 → 跳过非错误）
            {
              propagate: true,
              override_protected: true,
              base_url: flags.base_url,
              remote_contexts: flags.remote_contexts,
              validate_scoped: false,
            },
            options,
          ) {
          Ok(_) => td_local_context = Some(td_pair.1)
          // 未实现透传（诊断规则：Unsupported = 未实现待办，不当作 scoped 校验失败）
          Err(JsonLdError::Unsupported(m)) =>
            return Err(JsonLdError::Unsupported(m))
          Err(_) =>
            return Err(JsonLdError::InvalidContext("invalid scoped context"))
        }
      }
      "@reverse" =>
        // 反向映射（reverse 批——#ter15 oracle：非串 → invalid IRI mapping；
        // #ter50 oracle：串经 vocab 展开后非绝对 → invalid IRI mapping——
        // documentRelative=false，base 注入不救）
        match td_pair.1 {
          JsonValue::String(rev) => {
            let building = ActiveContext::{
              base,
              vocab,
              terms: new_terms,
              previous: None,
              default_language: None,
              default_direction: None,
              compact_by_iri: None,
              compact_reverse: None,
              compact_prefixes: None,
            }
            match IriExpander::expand_iri(_self, building, rev, false, true) {
              Ok(k) =>
                // keyword 形态非真关键字（"@ignoreMe" 形态）→ **整个定义放弃**
                // （REC 4.2.2 @reverse 臂明文："If the value associated with the
                // @reverse entry is a string having the form of a keyword, **return**;
                // processors SHOULD generate a warning"）。#tpr38/#tpr39 oracle：
                // term 无定义 ⇒ 键回落普通语义（不落反向映射），且**不得**再走到
                // 无 @id 兜底去报 invalid IRI mapping
                if has_keyword_form(k) && !is_keyword(k) {
                  return Ok(())
                } else if is_valid_absolute_iri(k) {
                  td_reverse = Some(k)
                } else {
                  return Err(JsonLdError::InvalidIri("invalid IRI mapping"))
                }
              Err(e) => return Err(e)
            }
          }
          _ => return Err(JsonLdError::InvalidIri("invalid IRI mapping"))
        }
      "@protected" => {
        // td 级保护位（REC 4.2.2 步 10）：非布尔 → invalid @protected value；
        // 1.0 模式 → invalid term definition
        match td_pair.1 {
          JsonValue::Bool(flag) => td_protected = flag
          _ =>
            return Err(JsonLdError::InvalidContext("invalid @protected value"))
        }
        if options.processing_mode is JsonLd10 {
          return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
      }
      "@index" => {
        // 索引映射（REC 4.2.2）：1.0 模式或容器不含 @index → invalid term definition；
        // 值须为串；IRI 展开结果须为 **IRI**（关键字/非绝对 → invalid term definition）
        // oracle：#tpi01（1.0 拒）/ #tpi03（关键字值拒）/ #tpi04（非串拒）
        if options.processing_mode is JsonLd10 || !td_container_has_index {
          return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
        match td_pair.1 {
          JsonValue::String(index_name) => {
            let building = ActiveContext::{
              base,
              vocab,
              terms: new_terms,
              previous: None,
              default_language: None,
              default_direction: None,
              compact_by_iri: None,
              compact_reverse: None,
              compact_prefixes: None,
            }
            match
              IriExpander::expand_iri(_self, building, index_name, false, true) {
              Ok(expanded_index_key) =>
                if is_valid_absolute_iri(expanded_index_key) {
                  // **存原始值**（term 名，如 "prop"）——展开期两用：① Value Expansion
                  // 以它为 active property（取该 term 的 type mapping，#tpi08/#tpi10
                  // oracle：`@index: "prop"` 且 prop 有 @type:@vocab ⇒ 索引成节点引用）
                  // ② **expanded index key** = 用时期再 IRI 展开得属性 IRI
                  td_index_mapping = Some(index_name)
                } else {
                  return Err(
                    JsonLdError::InvalidContext("invalid term definition"),
                  )
                }
              Err(e) => return Err(e)
            }
          }
          _ =>
            return Err(JsonLdError::InvalidContext("invalid term definition"))
        }
      }
      // 其余键按 REC 4.2.2 键白名单报错（"any entry other than @id, @reverse,
      // @container, @context, @direction, @index, @language, @nest, @prefix,
      // @protected, or @type → invalid term definition"）
      other =>
        return Err(
          JsonLdError::InvalidContext("invalid term definition (\{other})"),
        )
    }
  }
  // @id 与 @reverse 同 td 互斥（#ter14 oracle：invalid reverse property）；
  // @container 与 @reverse 同 td 互斥（#ter17 oracle：reverse 项不带容器）
  // reverse 项容器白名单（REC 4.2.2："if its value is neither @set, nor @index, nor
  // null, an invalid reverse property error"）——即 reverse **允许** @set/@index
  // （#t0063/#t0131 oracle：反向属性 + index 容器）；@id/@list/@language/@graph 等 → 错
  if td_reverse is Some(_) {
    if td_iri is Some(_) || td_id_null {
      return Err(JsonLdError::InvalidContext("invalid reverse property"))
    }
    match td_container {
      Some(ContainerType::Set) | Some(ContainerType::Index) | None => ()
      _ => return Err(JsonLdError::InvalidContext("invalid reverse property"))
    }
  }
  // reverse × nest 同 td 互斥（#ten06 oracle：invalid reverse property）
  // keyword 别名 × @prefix 组合禁（#tpr33 oracle）：IRI 映射为真关键字的 term
  // 携带 @prefix → invalid term definition
  let keyword_aliased = match td_iri {
    Some(k) => is_keyword(k)
    None => false
  }
  if td_prefix && keyword_aliased {
    return Err(JsonLdError::InvalidContext("invalid term definition"))
  }
  // reverse × nest 组合禁（#ten06 oracle）：@reverse term 携带 @nest →
  // invalid reverse property
  if td_reverse is Some(_) && td_nest is Some(_) {
    return Err(JsonLdError::InvalidContext("invalid reverse property"))
  }
  // 容器含 @type 的隐式 type mapping（REC 4.2.2）：未声明 @type ⇒ 置 @id；
  // 已声明则须为 @id/@vocab，否则 invalid type mapping（#tm017/#tm018/#tm019/
  // #tm020 oracle）
  if td_container_has_type {
    match td_datatype {
      None => td_datatype = Some("@id")
      Some(existing) =>
        if !(existing is "@id" || existing is "@vocab") {
          return Err(JsonLdError::InvalidContext("invalid type mapping"))
        }
    }
  }
  match
    StandardExpander::try_install_keyword_term_definition(
      _self, new_terms, term_name, td_pairs, td_protected, td_nest, flags, options,
    ) {
    Ok(true) => return Ok(())
    Ok(false) => ()
    Err(e) => return Err(e)
  }
  // 关键字**形**但非关键字（如 "@ignoreMe"）：REC "return; processors SHOULD
  // generate a warning"（忽略定义）——该忽略面挂 #pr34~#pr39 批；保守报错
  if term_name.get_char(0) is Some('@') {
    return Err(JsonLdError::InvalidContext("keyword redefinition"))
  }
  let final_iri = match
    StandardExpander::resolve_term_final_iri(
      _self, new_terms, base, vocab, term_name, td_id_null, td_iri, td_reverse,
    ) {
    Ok(iri) => iri
    Err(e) => return Err(e)
  }
  StandardExpander::install_term_definition(
    new_terms,
    term_name,
    TermDefinition::{
      iri: final_iri,
      datatype: td_datatype,
      container: td_container,
      reverse: td_reverse,
      local_context: td_local_context,
      context_base_url: definition_base_url(flags, options),
      index_mapping: td_index_mapping,
      graph_secondary: td_graph_secondary,
      language_mapping: td_language,
      direction_mapping: td_direction,
      is_protected: td_protected,
      is_prefix: td_is_prefix,
      nest: td_nest,
      simple_form: td_simple,
      graph_set: td_graph_set,
      container_set: td_container_set,
    },
    flags.override_protected,
  )
}

///|
/// JSON-LD 关键字全集判定（含 context 层键——元素层分派表只收 13 个元素层关键字，
/// 而关键字重定义规则要全集）
fn is_jsonld_keyword(name : String) -> Bool {
  name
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
/// 容器映射等价（TermDefinition 等价判定用；避免给 ContainerType 加 derive(Eq)）
fn container_type_matches(a : ContainerType, b : ContainerType) -> Bool {
  match (a, b) {
    (List, List)
    | (Set, Set)
    | (Language, Language)
    | (Index, Index)
    | (Id, Id) => true
    (Type, Type) | (Graph, Graph) => true
    _ => false
  }
}

///|
/// term 定义等价判定（REC 4.2.2 保护面："definition is not the same as previous
/// definition (**other than the value of protected**)"）——**除 protected 位外全等**
/// （iri/datatype/container/reverse/local_context 逐个比；#pr23/#pr24/#pr25/#pr27/
/// #pr41 等价允许 与 #pr26/#pr28/#pr42 不等价即错 的分界）
/// 先验注记：local_context 按 JsonValue 结构比较（键序敏感）——同语义异序的
/// scoped context 会判不等价，本批无 oracle，先记待办
fn term_definitions_equivalent(
  previous : TermDefinition,
  next : TermDefinition,
) -> Bool {
  let iri_same = match (previous.iri, next.iri) {
    (None, None) => true
    (Some(a), Some(b)) => a == b
    _ => false
  }
  let datatype_same = match (previous.datatype, next.datatype) {
    (None, None) => true
    (Some(a), Some(b)) => a == b
    _ => false
  }
  let container_same = match (previous.container, next.container) {
    (None, None) => true
    (Some(a), Some(b)) => container_type_matches(a, b)
    _ => false
  }
  let reverse_same = match (previous.reverse, next.reverse) {
    (None, None) => true
    (Some(a), Some(b)) => a == b
    _ => false
  }
  let local_context_same = match (previous.local_context, next.local_context) {
    (None, None) => true
    (Some(a), Some(b)) => a == b
    _ => false
  }
  iri_same &&
  datatype_same &&
  container_same &&
  reverse_same &&
  local_context_same
}

///|
/// 是否含任何受保护 term（空化门用：REC 4.1.2 步 5.2.1 "active context contains
/// any protected term definitions"）
fn has_protected_term(active : ActiveContext) -> Bool {
  for _, term_definition in active.terms {
    if term_definition.is_protected {
      return true
    }
  }
  false
}

///|
/// term 定义安装（REC 4.2.2 末段，@protected 批）：保护面 = `override protected =
/// false` 且已有定义受保护 ⇒ 新定义须与旧定义**等价（除 protected 位）**；
/// 等价 ⇒ **保留旧定义**（"Set definition to previous definition to retain the value
/// of protected"——#pr42 oracle）；不等价 ⇒ **protected term redefinition**。
/// 简单臂/td 对象臂/关键字臂三处同源（一笔一账：保护检查只有这一处）
fn StandardExpander::install_term_definition(
  new_terms : Map[String, TermDefinition],
  term_name : String,
  definition : TermDefinition,
  override_protected : Bool,
) -> Result[Unit, JsonLdError] {
  match new_terms.get(term_name) {
    Some(previous) =>
      if !override_protected && previous.is_protected {
        if term_definitions_equivalent(previous, definition) {
          return Ok(()) // 保留旧定义（含 protected 位）
        }
        return Err(JsonLdError::InvalidContext("protected term redefinition"))
      }
    None => ()
  }
  new_terms[term_name] = definition
  Ok(())
}

///|
/// 容器映射合法性验证（⑤后半——#tem01/#ter21/#tes01/#tes02 oracle）：
/// 串值 = 1.1 白名单 {@list,@set,@index,@language,@id,@type,@graph} /
/// 1.0 窄名单 {@list,@set,@index,@language}；数组仅 1.1 图组合
/// [@graph, @id|@index|@set]；其余类型/值 → invalid container mapping。
/// 仅验证不启用应用（container 字段仅 @language 存值——#ter35 依赖）
fn validate_container_value(
  value : JsonValue,
  options : JsonLdOptions,
) -> Result[Unit, JsonLdError] {
  let is_10 = options.processing_mode is JsonLd10
  match value {
    JsonValue::String(c) => {
      let valid_11 = c
        is ("@list"
        | "@set"
        | "@index"
        | "@language"
        | "@id"
        | "@type"
        | "@graph")
      let valid_10 = c is ("@list" | "@set" | "@index" | "@language")
      if (if is_10 { valid_10 } else { valid_11 }) {
        Ok(())
      } else {
        Err(JsonLdError::InvalidContext("invalid container mapping"))
      }
    }
    JsonValue::Array(items) => {
      // 数组形容器三形（1.1）：①单元素 = 裸形等价（#ts001 oracle——
      // ["@list"] 等价 "@list"）；②@graph 组合（#t0083 oracle：@graph +
      // 至多一个 @id|@index + 可选 @set，禁重复/未知成员）；③@set 并容
      //（#ts002 oracle：@set + 至多一个 @id|@type|@language|@index）。
      // @list 禁组合；空数组/未知成员拒
      if is_10 {
        return Err(JsonLdError::InvalidContext("invalid container mapping"))
      }
      let mut has_graph = false
      let mut has_set = false
      let mut has_list = false
      let mut key_count = 0
      let mut valid = items.length() > 0
      for item in items {
        match item {
          JsonValue::String("@graph") =>
            if has_graph {
              valid = false
            } else {
              has_graph = true
            }
          JsonValue::String("@set") =>
            if has_set {
              valid = false
            } else {
              has_set = true
            }
          JsonValue::String("@list") =>
            if has_list {
              valid = false
            } else {
              has_list = true
            }
          JsonValue::String(s) =>
            if s is ("@id" | "@type" | "@language" | "@index") {
              key_count += 1
            } else {
              valid = false
            }
          _ => valid = false
        }
      }
      let graph_combo = has_graph && key_count <= 1
      let set_combo = has_set && !has_list && !has_graph && key_count <= 1
      if valid && (items.length() == 1 || graph_combo || set_combo) {
        Ok(())
      } else {
        Err(JsonLdError::InvalidContext("invalid container mapping"))
      }
    }
    _ => Err(JsonLdError::InvalidContext("invalid container mapping"))
  }
}

///|
/// compact 自指环检测（⑤后半——#ter10 oracle）：值含冒号且冒号前 prefix =
/// 被定义的 term 名自身 → 展开即环。**显式放行**：suffix 以 "//" 开头 =
/// protocol-like IRI（scheme 形态——#t0067 oracle："http://…" 作 term 值非环）
fn is_self_prefix_compact(value : String, term_name : String) -> Bool {
  match colon_index(value) {
    Some(at) =>
      if at > 0 {
        let prefix = split_first_colon(value, at).0
        prefix == term_name &&
        !(split_first_colon(value, at).1.get_char(0) is Some('/') &&
        split_first_colon(value, at).1.get_char(1) is Some('/'))
      } else {
        false
      }
    None => false
  }
}

///|
/// terms 拷贝并剔除单键（自映射排除用——#t0071/#t0072 oracle）
fn terms_without(
  terms : Map[String, TermDefinition],
  exclude : String,
) -> Map[String, TermDefinition] {
  let out : Map[String, TermDefinition] = Map([])
  for key, definition in terms {
    if key != exclude {
      out[key] = definition
    }
  }
  out
}

///|
/// 关键字 term 定义臂（REC 4.2.2 开头三步 + @protected 批）：
/// Ok(true)=已安装并应直接返回；Ok(false)=非关键字 term 交常规路径。
fn StandardExpander::try_install_keyword_term_definition(
  _self : StandardExpander,
  new_terms : Map[String, TermDefinition],
  term_name : String,
  td_pairs : Array[(String, JsonValue)],
  td_protected : Bool,
  td_nest : String?,
  flags : ContextFlags,
  options : JsonLdOptions,
) -> Result[Bool, JsonLdError] {
  if !is_jsonld_keyword(term_name) {
    return Ok(false)
  }
  if options.processing_mode is JsonLd10 && term_name is "@type" {
    return Err(JsonLdError::InvalidContext("keyword redefinition"))
  }
  let mut only_allowed_entries = true
  let mut has_allowed_entry = false
  let mut keyword_container : ContainerType? = None
  for td_pair in td_pairs {
    match td_pair.0 {
      "@container" =>
        match td_pair.1 {
          JsonValue::String("@set") => {
            keyword_container = Some(ContainerType::Set)
            has_allowed_entry = true
          }
          _ => only_allowed_entries = false
        }
      "@protected" => has_allowed_entry = true
      _ => only_allowed_entries = false
    }
  }
  if !only_allowed_entries || !has_allowed_entry {
    return Err(JsonLdError::InvalidContext("keyword redefinition"))
  }
  match
    StandardExpander::install_term_definition(
      new_terms,
      term_name,
      TermDefinition::{
        iri: Some(term_name),
        datatype: None,
        container: keyword_container,
        reverse: None,
        local_context: None,
        context_base_url: definition_base_url(flags, options),
        index_mapping: None,
        graph_secondary: None,
        is_protected: td_protected,
        language_mapping: None,
        direction_mapping: None,
        is_prefix: None,
        nest: td_nest,
        simple_form: false,
        graph_set: false,
        container_set: false,
      },
      flags.override_protected,
    ) {
    Ok(_) => Ok(true)
    Err(e) => Err(e)
  }
}

///|
/// term 最终 IRI 映射（REC 4.2.2 无 @id 位三路）
fn StandardExpander::resolve_term_final_iri(
  _self : StandardExpander,
  new_terms : Map[String, TermDefinition],
  base : String?,
  vocab : String?,
  term_name : String,
  td_id_null : Bool,
  td_iri : String?,
  td_reverse : String?,
) -> Result[String?, JsonLdError] {
  if td_id_null {
    return Ok(None)
  }
  match td_iri {
    Some(iri) => Ok(Some(iri))
    None =>
      match td_reverse {
        Some(rev) => Ok(Some(rev))
        None => {
          let building = ActiveContext::{
            base,
            vocab,
            terms: new_terms,
            previous: None,
            default_language: None,
            default_direction: None,
            compact_by_iri: None,
            compact_reverse: None,
            compact_prefixes: None,
          }
          match
            IriExpander::expand_iri(_self, building, term_name, false, true) {
            Ok(k) =>
              if is_valid_absolute_iri(k) || is_bnode_label(k) {
                Ok(Some(k))
              } else {
                Err(JsonLdError::InvalidIri("invalid IRI mapping"))
              }
            Err(e) => Err(e)
          }
        }
      }
  }
}
