// ===== 役C3 移防⑤二轮（to_rdf 15 行）：数值典范直调 / langtag 直调 /
// @json 哨兵无 raw / 非法 datatype 存活面 / generalized bnode 反向谓词。
// trdf5 系为黑盒 _test 够不着私 fn——本文件为白盒直调面。=====

///|
fn tr9_options() -> JsonLdOptions {
  {
    base: None,
    expand_context: None,
    processing_mode: JsonLd11,
    load_context: None,
    rdf_direction: None,
    produce_generalized_rdf: false,
    compact_arrays: true,
    compact_to_relative: true,
    frame_expansion: false,
    omit_graph: false,
    use_native_types: false,
    use_rdf_type: false,
  }
}

///|
test "tr9: canonical number direct calls (520/563)" {
  // "1.5e3"：指数字段循环在 while i<len 守卫处退出（494 None 臂不可达
  // ——get_char 恒不越界，⑤ 定论）→ 整形臂零添（520）→ "1500"
  match nq_canonical_number("1.5e3", false) {
    (form, false) => assert_eq(form, "1500")
    _ => fail("494/520: expected 1.5e3 -> 1500 integer form")
  }
  // "1.0e-1"：整形门不过（sig.length 2 > -shift 2 为假）→ double 形尾零
  // 削减（563）→ "1.0E-1"
  match nq_canonical_number("1.0e-1", false) {
    (form, true) => assert_eq(form, "1.0E-1")
    _ => fail("563: expected 1.0e-1 -> 1.0E-1 double form")
  }
  // 492 证伪注记：JSON 数字文法指数后恒数字或串尾（Lexer 保证）——
  // 非数字中断臂不可达；542 证伪注记：sig 前导零 505-508 先剥，
  // int_digits = sig+尾零 恒无前导零（all_zero 已 512 守）——前剥臂不可达
  //（563 = "1.0e-1" 双形削尾零，实测闭合）
}

///|
test "tr9: langtag direct (582)" {
  // 段长 >8 后遇 '-'（582——seg_len > 8 分支）
  assert_true(!nq_valid_langtag("toolongtag-x"))
  // 空段遇 '-'（582——seg_len == 0 分支）
  assert_true(!nq_valid_langtag("a--b"))
  // 对照：合法标签
  assert_true(nq_valid_langtag("en-US"))
}

///|
test "tr9: @json sentinel without raw (397)" {
  // 值对象 @type @json 但值为普通串（raw None）→ 词面弃（397 None 臂）
  match
    to_rdf_document(
      "{\"http://p/\":{\"@value\":\"plain\",\"@type\":\"@json\"}}",
      tr9_options(),
    ) {
    Ok(quads) => assert_true(quads.length() == 0)
    Err(_) => fail("397: expected @json string-value literal dropped")
  }
}

///|
test "tr9: illegal datatype char survival (413)" {
  // 值位 @type 含文法外字符「|」——展开门 is_valid_absolute_iri 只拒空白
  //（expand 1433），「|」存活到 to_rdf；nq_iri_chars_legal（to_rdf 91）拒
  // ⇒ 413 None 臂弃词面（ quad = 0）。空格形在展开期即拒（"invalid typed
  // value"）——两道门非同 gate 的实证
  match
    to_rdf_document(
      "{\"http://p/\":{\"@value\":\"5\",\"@type\":\"http://a/x|y\"}}",
      tr9_options(),
    ) {
    Ok(quads) => assert_eq(quads.length(), 0)
    Err(_) => fail("413: expected pipe-char datatype tolerated to to_rdf gate")
  }
}

///|
test "tr9: generalized bnode reverse predicate (898/901)" {
  let input = "{\"@id\":\"http://a/x/\",\"@reverse\":{\"_:p\":{\"@id\":\"http://a/y/\"}}}"
  // ⑤ 定论（coverage-baseline 移防⑤）：bnode 谓词展开侧不可装机——
  // expand 1695 反向键须绝对 IRI（"_:p" scheme "_" 非法）⇒ 反向项整项
  // 拒，generalized 旗无关。行为断言 = 两档皆无 _:p 四元组（回归牙）
  let gen = { ..tr9_options(), produce_generalized_rdf: true, }
  match to_rdf_document(input, gen) {
    Ok(quads) => {
      let hit = quads
        .iter()
        .any(fn(q) {
          match q.predicate() {
            BlankNode(label) => label == "p"
            _ => false
          }
        })
      assert_true(!hit)
    }
    Err(_) => fail("898: expected Ok (reverse entry dropped at expansion)")
  }
  match to_rdf_document(input, tr9_options()) {
    Ok(quads) => {
      let hit = quads
        .iter()
        .any(fn(q) {
          match q.predicate() {
            BlankNode(label) => label == "p"
            _ => false
          }
        })
      assert_true(!hit)
    }
    Err(_) => fail("901: expected Ok (reverse entry dropped at expansion)")
  }
}

// ===== langtag 良构收紧役（BCP47 §2.2.9 对拍）：oracle = wooorm/bcp-47
// 2.1.1（.bak 快照 commit 24bf878，MIT；fixtures 以 {normalize:false} 生成
// ——默认 normalize:true 会重写 i-klingon→tlh 吃期望轴）。92 正例全单 +
// 负例转录（test/parse.js 六警告族 + 位序族 + 切分预检族）+ 分歧账钉
// （尾段 x 无内容 = bcp-47 过收、本实现拒；singleton 重复 = ABNF 合法
// 不拒）。=====

///|
test "bcp47 sweep: 92 corpus tags all well-formed" {
  let tags = [
    "aa", "aa-111", "aa-7-123abc-abc-a-12", "aa-b1b1b", "aa-b1b1b-6a8b-cccccc", "aa-bb",
    "aa-bbb", "aa-bbb-ccc-1111-ccccc-b1b1b", "aa-bbb-ccc-ddd", "aa-bbbb", "aa-bbbb-cc",
    "aa-x-1234ab-d", "aaa-bbb-ccc", "aaa-bbb-ccc-ddd-abcd-123-abc123-0abc-b-01-abc123-x-01ab-abc12",
    "aaaa", "aaaaa", "aaaaaa", "aaaaaaa", "aaaaaaaa", "afb", "ar-afb", "art-lojban",
    "ast", "az-Arab-x-AZE-derbend", "az-Latn", "cel-gaulish", "cmn-Hans-CN", "de",
    "de-CH-1901", "de-CH-x-phonebk", "de-DE", "de-DE-u-co-phonebk", "de-Qaaa", "en",
    "en-GB-oed", "en-US", "en-US-u-islamcal", "en-US-x-twain", "en-a-myext-b-another",
    "es-005", "es-419", "fr", "fr-CA", "hak", "hy-Latn-IT-arevela", "i-ami", "i-bnn",
    "i-default", "i-enochian", "i-hak", "i-klingon", "i-lux", "i-mingo", "i-navajo",
    "i-pwn", "i-tao", "i-tay", "i-tsu", "ja", "mas", "no-bok", "no-nyn", "pt-ao1990",
    "qaa-Qaaa-QM-x-southern", "sgn-BE-FR", "sgn-BE-NL", "sgn-CH-DE", "sl-IT-nedis",
    "sl-nedis", "sl-rozaj", "sl-rozaj-biske", "sr-Cyrl", "sr-Latn", "sr-Latn-QM",
    "sr-Latn-RS", "sr-Qaaa-RS", "x-111-aaaaa-BBB", "x-whatever", "yue-HK", "zh-CN-a-myext-x-private",
    "zh-Hans", "zh-Hans-CN", "zh-Hant", "zh-Hant-HK", "zh-cmn-Hans-CN", "zh-guoyu",
    "zh-hakka", "zh-min", "zh-min-nan", "zh-xiang", "zh-yue", "zh-yue-HK",
  ]
  assert_eq(tags.length(), 92)
  for t in tags {
    assert_true(nq_valid_langtag(t))
  }
}

///|
test "bcp47 negatives: six warning families + position families + prescan" {
  let bad = [
    // bcp-47 test/parse.js 六警告族转录（码 1-6）
    "en-GB-abcdefghi", // 1 variant >8
     "aa-bbb-ccc-ddd-eee", // 3 extlang >3
     "en-i-abcdefghi", // 2 extension >8
     "en-i-a", // 4 empty extension
     "en-x-abcdefghi", // 5 privateuse >8
     "abcdefghijklmnopqrstuvwxyz", // 6 primary >8
    // 位序/成分族（预演七分歧——旧松门全收，文法轴拒）
     "e-GB", // 主语言 1 位（ABNF 2-8）
     "en-a", // 扩展内容 <2
     "en-a-b", // 扩展内容段 1 位
     "en-Latn-Latn", // script 位重复=残尾
     "en-US-US", // region 位重复=残尾
     "en-1", // 1 位段非任何合法成分
     "yue-Hants-419", // 现实形笔误：Hants 成 variant、region 滞后=残尾
     "en-a1b", // extlang 位 3 位非全字母=残尾
     "en-gb1", // region 位 3 位非全数字=残尾
    // 切分预检族
     "a--b", "en-", "-en", "", "a b",
    // 私有使用族
     "x", // 单段无私有使用内容
     "en-x", // 尾段 x 无内容（分歧账：bcp-47 过收，ABNF 须 1* 子段）
  ]
  for t in bad {
    assert_true(!nq_valid_langtag(t))
  }
}

///|
test "bcp47 edges: case folding + duplicate singletons + privateuse" {
  assert_true(nq_valid_langtag("I-KLINGON")) // grandfathered 大小写不敏感
  assert_true(nq_valid_langtag("EN-US"))
  assert_true(nq_valid_langtag("Sgn-BE-FR"))
  // singleton 重复各成组=ABNF 合法（唯一性属 §2.2.6 语义项——与 bcp-47 一致）
  assert_true(nq_valid_langtag("en-a-xx-a-yy"))
  assert_true(nq_valid_langtag("de-u-co-phonebk-u-ca-gregory"))
  assert_true(nq_valid_langtag("x-1")) // 私有使用整 tag 1 位内容
  assert_true(nq_valid_langtag("en-x-1")) // 尾段私有使用 1 位内容
  assert_true(nq_valid_langtag("en-1234")) // 4 位数字起=短 variant（反直觉正例）
  assert_true(!nq_valid_langtag("abcde-efg")) // 5-8 位主语言后无 extlang 位（efg ⇒ 残尾拒）
}
