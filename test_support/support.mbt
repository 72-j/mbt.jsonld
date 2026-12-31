///|
/// 比对归一：对象键序不敏感（键按字典序重排，递归）；数组保序。
/// 定位：本品 = 比对归一器，**非** RFC 8785 JCS；对外 JCS 规范化用
/// `@jsonld.jcs_serialize`（#tjs01~23）。
pub fn json_canonical(value : @jsonld.JsonValue) -> @jsonld.JsonValue {
  match value {
    @jsonld.JsonValue::Object(pairs) => {
      let sorted = pairs.map(fn(pair) { (pair.0, json_canonical(pair.1)) })
      sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
      @jsonld.JsonValue::Object(sorted)
    }
    @jsonld.JsonValue::Array(items) =>
      @jsonld.JsonValue::Array(items.map(json_canonical))
    other => other
  }
}

///|
/// JSON-LD 文档比对（W3C README「JSON-LD Object comparison」移植）：
/// 通用文档比对器——对象键序不敏感；数组默认无序——唯一例外 @list 键下的
/// 数组保序；标量严格相等。语言标签大小写不敏感项未采（从严）。
pub fn canonical_for_suite(value : @jsonld.JsonValue) -> @jsonld.JsonValue {
  canonical_suite_inner(value, false)
}

///|
fn canonical_suite_inner(
  value : @jsonld.JsonValue,
  order_significant : Bool,
) -> @jsonld.JsonValue {
  match value {
    @jsonld.JsonValue::Object(pairs) => {
      let sorted = pairs.map(fn(pair) {
        (pair.0, canonical_suite_inner(pair.1, pair.0 is "@list"))
      })
      sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
      @jsonld.JsonValue::Object(sorted)
    }
    @jsonld.JsonValue::Array(items) =>
      if order_significant {
        @jsonld.JsonValue::Array(
          items.map(fn(item) { canonical_suite_inner(item, false) }),
        )
      } else {
        let canon = items.map(fn(item) { canonical_suite_inner(item, false) })
        canon.sort_by(json_total_compare)
        @jsonld.JsonValue::Array(canon)
      }
    other => other
  }
}

///|
/// JsonValue 全序比较（套件无序数组排序用）：变体秩 -> 内容逐层
fn json_total_compare(a : @jsonld.JsonValue, b : @jsonld.JsonValue) -> Int32 {
  let rank = fn(v : @jsonld.JsonValue) -> Int32 {
    match v {
      @jsonld.JsonValue::Null => 0
      @jsonld.JsonValue::Bool(_) => 1
      @jsonld.JsonValue::Number(_) => 2
      @jsonld.JsonValue::String(_) => 3
      @jsonld.JsonValue::Array(_) => 4
      @jsonld.JsonValue::Object(_) => 5
    }
  }
  let ra = rank(a)
  let rb = rank(b)
  if ra != rb {
    return ra - rb
  }
  match (a, b) {
    (@jsonld.JsonValue::Bool(x), @jsonld.JsonValue::Bool(y)) =>
      match (x, y) {
        (true, false) => 1
        (false, true) => -1
        _ => 0
      }
    (@jsonld.JsonValue::Number(x), @jsonld.JsonValue::Number(y)) => x.compare(y)
    (@jsonld.JsonValue::String(x), @jsonld.JsonValue::String(y)) => x.compare(y)
    (@jsonld.JsonValue::Array(xs), @jsonld.JsonValue::Array(ys)) => {
      let n = if xs.length() < ys.length() { xs.length() } else { ys.length() }
      for i in 0..<n {
        let c = json_total_compare(xs[i], ys[i])
        if c != 0 {
          return c
        }
      }
      xs.length().compare(ys.length())
    }
    (@jsonld.JsonValue::Object(xs), @jsonld.JsonValue::Object(ys)) => {
      let n = if xs.length() < ys.length() { xs.length() } else { ys.length() }
      for i in 0..<n {
        let c = xs[i].0.compare(ys[i].0)
        if c != 0 {
          return c
        }
        let cv = json_total_compare(xs[i].1, ys[i].1)
        if cv != 0 {
          return cv
        }
      }
      xs.length().compare(ys.length())
    }
    _ => 0
  }
}

///|
/// JSON-LD 文档同构判定（bnode 双射兜底）：通用同构比对器——
/// 直比比对不过时，bnode 词面升为存在变量——存在标签双射 f 使 relabel 后
/// 规范形逐字节相等 => 同构成立。词面位三条断言（flatten 输出形）：
/// 谓词键位 / "@id" 值位 / "@type" 数组串值位；"@value" 字面量串不重标。
/// 标签数 > 8 直接 false（8 是排列数工作界）。
pub fn isomorphic_for_suite(
  ours : @jsonld.JsonValue,
  expected : @jsonld.JsonValue,
) -> Bool {
  let ours_norm = jv_sort_graph_arrays(ours)
  let expected_norm = jv_sort_graph_arrays(expected)
  let ours_canon = @jsonld.render_json(canonical_for_suite(ours_norm))
  let expected_canon = @jsonld.render_json(canonical_for_suite(expected_norm))
  if ours_canon == expected_canon {
    return true
  }
  let la : Map[String, Bool] = Map([])
  jv_bnode_labels(ours, la)
  let lb : Map[String, Bool] = Map([])
  jv_bnode_labels(expected, lb)
  if la.length() != lb.length() || la.length() > 8 {
    return false
  }
  let left = la.keys().collect()
  left.sort()
  let right = lb.keys().collect()
  right.sort()
  jv_bnode_assign(left, right, 0, Map([]), Map([]), ours, expected_canon)
}

///|
/// @graph 数组排序规范化（低成本路线）：对象含 @graph 键且值为数组 => 元素
/// 按 canonical 词形排序（深走全树）；其余结构原样递归
fn jv_sort_graph_arrays(value : @jsonld.JsonValue) -> @jsonld.JsonValue {
  match value {
    @jsonld.JsonValue::Object(pairs) => {
      let new_pairs : Array[(String, @jsonld.JsonValue)] = []
      for pair in pairs {
        new_pairs.push((pair.0, jv_sort_graph_arrays(pair.1)))
      }
      for i, pair in new_pairs {
        if pair.0 == "@graph" {
          match pair.1 {
            @jsonld.JsonValue::Array(items) => {
              let keyed : Array[(String, @jsonld.JsonValue)] = []
              for item in items {
                keyed.push(
                  (@jsonld.render_json(canonical_for_suite(item)), item),
                )
              }
              keyed.sort_by(fn(a, b) { String::compare(a.0, b.0) })
              let sorted : Array[@jsonld.JsonValue] = []
              for kv in keyed {
                sorted.push(kv.1)
              }
              new_pairs[i] = (pair.0, @jsonld.JsonValue::Array(sorted))
            }
            _ => ()
          }
        }
      }
      @jsonld.JsonValue::Object(new_pairs)
    }
    @jsonld.JsonValue::Array(items) => {
      let new_items : Array[@jsonld.JsonValue] = []
      for item in items {
        new_items.push(jv_sort_graph_arrays(item))
      }
      @jsonld.JsonValue::Array(new_items)
    }
    _ => value
  }
}

///|
fn term_is_bnode(value : String) -> Bool {
  value.length() >= 2 && value[0] == '_' && value[1] == ':'
}

///|
/// bnode 词面收集（三条断言位递归全走；词面去重入表）
fn jv_bnode_labels(value : @jsonld.JsonValue, into : Map[String, Bool]) -> Unit {
  match value {
    @jsonld.JsonValue::Object(pairs) =>
      for pair in pairs {
        if term_is_bnode(pair.0) {
          into[pair.0] = true
        }
        match (pair.0, pair.1) {
          ("@id", @jsonld.JsonValue::String(word)) =>
            if term_is_bnode(word) {
              into[word] = true
            }
          ("@type", @jsonld.JsonValue::Array(items)) =>
            for item in items {
              match item {
                @jsonld.JsonValue::String(word) =>
                  if term_is_bnode(word) {
                    into[word] = true
                  }
                _ => ()
              }
            }
          _ => ()
        }
        jv_bnode_labels(pair.1, into)
      }
    @jsonld.JsonValue::Array(items) =>
      for item in items {
        jv_bnode_labels(item, into)
      }
    _ => ()
  }
}

///|
/// bnode 词面重标（三条断言位替换——与收集位对称；mapping 只含 bnode 词面）
fn jv_relabel_bnodes(
  value : @jsonld.JsonValue,
  mapping : Map[String, String],
) -> @jsonld.JsonValue {
  match value {
    @jsonld.JsonValue::Object(pairs) => {
      let out : Array[(String, @jsonld.JsonValue)] = []
      for pair in pairs {
        let key = match mapping.get(pair.0) {
          Some(relabeled) => relabeled
          None => pair.0
        }
        let value_out = match (pair.0, pair.1) {
          ("@id", @jsonld.JsonValue::String(word)) =>
            match mapping.get(word) {
              Some(relabeled) => @jsonld.JsonValue::String(relabeled)
              None => pair.1
            }
          ("@type", @jsonld.JsonValue::Array(items)) =>
            @jsonld.JsonValue::Array(
              items.map(fn(item) {
                match item {
                  @jsonld.JsonValue::String(word) =>
                    match mapping.get(word) {
                      Some(relabeled) => @jsonld.JsonValue::String(relabeled)
                      None => item
                    }
                  _ => item
                }
              }),
            )
          _ => jv_relabel_bnodes(pair.1, mapping)
        }
        out.push((key, value_out))
      }
      @jsonld.JsonValue::Object(out)
    }
    @jsonld.JsonValue::Array(items) =>
      @jsonld.JsonValue::Array(
        items.map(fn(item) { jv_relabel_bnodes(item, mapping) }),
      )
    other => other
  }
}

///|
/// 标签双射回溯（left 逐个向 right 未用词面派位；满位即重标比对）
fn jv_bnode_assign(
  left : Array[String],
  right : Array[String],
  depth : Int32,
  mapping : Map[String, String],
  used : Map[String, Bool],
  ours : @jsonld.JsonValue,
  expected_canon : String,
) -> Bool {
  if depth == left.length() {
    let relabeled = jv_relabel_bnodes(ours, mapping)
    return @jsonld.render_json(canonical_for_suite(relabeled)) == expected_canon
  }
  for j in 0..<right.length() {
    if !used.contains(right[j]) {
      used[right[j]] = true
      mapping[left[depth]] = right[j]
      if jv_bnode_assign(
          left,
          right,
          depth + 1,
          mapping,
          used,
          ours,
          expected_canon,
        ) {
        return true
      }
      used.remove(right[j])
    }
  }
  false
}
