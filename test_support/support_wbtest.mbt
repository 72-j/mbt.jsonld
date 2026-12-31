///|
test "support: json_canonical object/array arms" {
  match
    json_canonical(
      @jsonld.JsonValue::Object([
        ("b", @jsonld.JsonValue::Number(1)),
        ("a", @jsonld.JsonValue::Number(2)),
      ]),
    ) {
    @jsonld.JsonValue::Object(pairs) => assert_eq(pairs[0].0, "a")
    _ => fail("expected canonical object")
  }
  match
    json_canonical(
      @jsonld.JsonValue::Array([
        @jsonld.JsonValue::Number(2),
        @jsonld.JsonValue::Number(1),
      ]),
    ) {
    @jsonld.JsonValue::Array(items) =>
      assert_eq(items[0], @jsonld.JsonValue::Number(2))
    _ => fail("expected canonical array")
  }
}

///|
test "support: json_total_compare arms" {
  assert_eq(
    json_total_compare(
      @jsonld.JsonValue::Bool(true),
      @jsonld.JsonValue::Bool(false),
    ),
    1,
  )
  assert_eq(
    json_total_compare(
      @jsonld.JsonValue::Bool(false),
      @jsonld.JsonValue::Bool(true),
    ),
    -1,
  )
  assert_eq(
    json_total_compare(
      @jsonld.JsonValue::Bool(true),
      @jsonld.JsonValue::Bool(true),
    ),
    0,
  )
  assert_eq(
    json_total_compare(
      @jsonld.JsonValue::Array([@jsonld.JsonValue::Number(1)]),
      @jsonld.JsonValue::Array([
        @jsonld.JsonValue::Number(1),
        @jsonld.JsonValue::Number(2),
      ]),
    ),
    -1,
  )
}

///|
test "support: isomorphic fast path and bnode graph faces" {
  assert_true(
    isomorphic_for_suite(
      @jsonld.JsonValue::Number(1),
      @jsonld.JsonValue::Number(1),
    ),
  )
  assert_true(
    !isomorphic_for_suite(
      @jsonld.JsonValue::Number(1),
      @jsonld.JsonValue::Number(2),
    ),
  )
  let ours = match
    @jsonld.parse_json(
      "{\"@graph\":[{\"@id\":\"_:x\",\"http://p/\":[{\"@value\":1}]},{\"@id\":\"_:y\",\"http://q/\":[{\"@value\":2}]}]}",
    ) {
    Ok(v) => v
    Err(_) => fail("parse failed")
  }
  let expected = match
    @jsonld.parse_json(
      "{\"@graph\":[{\"@id\":\"_:y\",\"http://q/\":[{\"@value\":2}]},{\"@id\":\"_:x\",\"http://p/\":[{\"@value\":1}]}]}",
    ) {
    Ok(v) => v
    Err(_) => fail("parse failed")
  }
  assert_true(isomorphic_for_suite(ours, expected))
  assert_true(!isomorphic_for_suite(ours, @jsonld.JsonValue::Number(1)))
}

///|
fn support_parse(text : String) -> @jsonld.JsonValue {
  match @jsonld.parse_json(text) {
    Ok(v) => v
    Err(_) => abort("support parse failed")
  }
}

///|
test "support: iso sort-skip and relabel faces" {
  // @graph 值非数组 -> 排序跳过臂：同形直比真
  let g_obj = "{\"@graph\":{\"@id\":\"http://a/\",\"http://p/\":\"v\"}}"
  assert_true(isomorphic_for_suite(support_parse(g_obj), support_parse(g_obj)))
  // @type 数组非串项：收集跳过 + 重标保留
  let tn = "{\"@id\":\"_:a\",\"@type\":[123],\"http://p/\":\"v\"}"
  let tn2 = "{\"@id\":\"_:b\",\"@type\":[123],\"http://p/\":\"v\"}"
  assert_true(isomorphic_for_suite(support_parse(tn), support_parse(tn2)))
  // @type 固定 IRI 不在重标映射 -> 保留原形
  let ti = "{\"@id\":\"_:a\",\"@type\":[\"http://fixed/\"],\"http://p/\":\"v\"}"
  let ti2 = "{\"@id\":\"_:b\",\"@type\":[\"http://fixed/\"],\"http://p/\":\"v\"}"
  assert_true(isomorphic_for_suite(support_parse(ti), support_parse(ti2)))
}
