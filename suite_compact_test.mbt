///|
/// compact 套件 harness（J6——spec §8.41）：manifest 驱动 246 例两桶
/// （229 正 + 17 负），判定 = canonical_for_suite 直比 + bnode 双射兜底
/// （isomorphic_for_suite 复用——bnode 输入面标签序差）。
/// 通道 = compact_document(输入原文, context 文件原文, options)。
async test "compact suite harness: manifest-driven buckets" {
  let manifest_text = @utf8.decode(
    @fs.read_file("./.rdf-tests/json-ld-api/compact-manifest.jsonld").binary(),
  )
  let doc = match @jsonld.parse_json(manifest_text) {
    Ok(doc) => doc
    Err(_) => fail("manifest parse failed")
  }
  let sequence = match json_object_get(doc, "sequence") {
    Some(@jsonld.JsonValue::Array(entries)) => entries
    _ => fail("manifest sequence missing")
  }
  // J6 首波 + 役2-10（容器逆形/scoped/@graph/gen-delim/tpi/tdi/杂族/graph
  // shaped 续批）（2026-09-29；195/246 plain——缺口在册 §8.42-§8.52）

  let migrated : Array[String] = [
    "#t0001", "#t0002", "#t0003", "#t0004", "#t0005", "#t0006", "#t0007", "#t0008",
    "#t0009", "#t0010", "#t0011", "#t0012", "#t0013", "#t0014", "#t0015", "#t0016",
    "#t0017", "#t0018", "#t0019", "#t0020", "#t0021", "#t0022", "#t0023", "#t0024",
    "#t0025", "#t0026", "#t0027", "#t0028", "#t0029", "#t0030", "#t0031", "#t0032",
    "#t0033", "#t0034", "#t0035", "#t0036", "#t0037", "#ta038", "#t0039", "#t0040",
    "#t0041", "#t0042", "#t0043", "#t0044", "#t0045", "#t0046", "#t0048", "#t0047",
    "#t0049", "#t0050", "#t0051", "#t0052", "#t0053", "#t0054", "#t0055", "#t0056",
    "#t0057", "#t0058", "#t0059", "#t0060", "#t0061", "#t0062", "#t0063", "#t0064",
    "#t0065", "#t0066", "#t0067", "#t0068", "#t0069", "#t0070", "#t0071", "#t0072",
    "#t0073", "#t0074", "#t0075", "#t0076", "#t0077", "#t0078", "#t0079", "#t0080",
    "#t0081", "#t0082", "#t0083", "#t0084", "#t0085", "#t0086", "#t0087", "#t0088",
    "#t0089", "#t0090", "#t0091", "#t0092", "#t0093", "#t0094", "#t0095", "#t0096",
    "#t0097", "#t0098", "#t0099", "#t0100", "#t0101", "#t0102", "#t0103", "#t0104",
    "#t0105", "#t0106", "#t0107", "#t0108", "#t0109", "#t0110", "#t0111", "#t0112",
    "#t0113", "#t0114", "#tc001", "#tc002", "#tc003", "#tc004", "#tc005", "#tc006",
    "#tc007", "#tc008", "#tc009", "#tc010", "#tc011", "#tc020", "#tc012", "#tc013",
    "#tc014", "#tc015", "#tc016", "#tc017", "#tc018", "#tc019", "#tc021", "#tc022",
    "#tc023", "#tc024", "#tc025", "#tc026", "#tc027", "#tc028", "#tdi01", "#tdi02",
    "#tdi03", "#tdi04", "#tdi05", "#tdi06", "#tdi07", "#te001", "#te002", "#ten01",
    "#tep05", "#tep06", "#tep07", "#tep08", "#tep09", "#tep10", "#tep11", "#tep12",
    "#tep13", "#tep14", "#tep15", "#tin01", "#tin02", "#tin03", "#tin04", "#tin05",
    "#tjs01", "#tjs02", "#tjs03", "#tjs04", "#tjs05", "#tjs06", "#tjs07", "#tjs09",
    "#tjs08", "#tjs10", "#tjs11", "#tli01", "#tli02", "#tli03", "#tli04", "#tli05",
    "#tm001", "#tm002", "#tm003", "#tm004", "#tm005", "#tm006", "#tla01", "#tm007",
    "#tm008", "#tm009", "#tm010", "#tm011", "#tm012", "#tm013", "#tm014", "#tm015",
    "#tm016", "#tm017", "#tm018", "#tm019", "#tm020", "#tm021", "#tm022", "#tm023",
    "#tn001", "#tn002", "#tn003", "#tn004", "#tn005", "#tn006", "#tn007", "#tn008",
    "#tn009", "#tn010", "#tn011", "#ttn01", "#ttn02", "#ttn03", "#tp001", "#tp002",
    "#tp003", "#tp004", "#tp005", "#tp006", "#tp007", "#tp008", "#tpi01", "#tpi02",
    "#tpi03", "#tpi04", "#tpi05", "#tpi06", "#tpr01", "#tpr02", "#tpr03", "#tpr04",
    "#tpr05", "#ts001", "#ts002", "#tr001", "#tr002",
    // —— 套件版本推进批（2026-12-05，ffdb326 → fd4f7eb；spec §9.9）——
    // #t0115（PR#703/707 redo，specVersion 1.1）：空数组值 + candidate
    // selection——值无 @list ⇒ @list 容器 term 不入 IRI 压缩候选 ⇒ 属性保持
    // 全形 IRI（ex:id 压缩、http://example.org/prop 不压缩）
     "#t0115",
  ]
  let deferred : Array[String] = []
  let plain : Array[String] = []
  for entry in sequence {
    let id = match json_string_get(entry, "@id") {
      Some(id) => id
      None => continue
    }
    let is_neg = match json_object_get(entry, "@type") {
      Some(@jsonld.JsonValue::Array(kinds)) => {
        let mut neg = false
        for k in kinds {
          match k {
            @jsonld.JsonValue::String(kind) =>
              if kind == "jld:NegativeEvaluationTest" {
                neg = true
              }
            _ => ()
          }
        }
        neg
      }
      _ => false
    }
    if migrated.contains(id) {
      plain.push(id)
      let input_path = match json_string_get(entry, "input") {
        Some(p) => p
        None => fail("\{id}: migrated but no input")
      }
      let context_path = match json_string_get(entry, "context") {
        Some(p) => p
        None => fail("\{id}: migrated but no context")
      }
      let input_text = @utf8.decode(
        @fs.read_file("./.rdf-tests/json-ld-api/" + input_path).binary(),
      )
      let context_text = @utf8.decode(
        @fs.read_file("./.rdf-tests/json-ld-api/" + context_path).binary(),
      )
      let context_map : Map[String, String] = Map([])
      match @jsonld.parse_json(input_text) {
        Ok(parsed_input) =>
          match base_for_entry(entry) {
            Some(anchor_url) =>
              preload_contexts(anchor_url, parsed_input, context_map)
            None => ()
          }
        Err(_) => ()
      }
      let options = options_for(entry, context_map)
      match @jsonld.compact_document(input_text, context_text, options) {
        Err(_) => if !is_neg { fail("\{id}: 正例 compact 报错") }
        Ok(compacted) =>
          if is_neg {
            fail("\{id}: 负例意外全绿")
          } else {
            let expect_path = match json_string_get(entry, "expect") {
              Some(ep) => ep
              None => fail("\{id}: 正例无 expect")
            }
            let expect_text = @utf8.decode(
              @fs.read_file("./.rdf-tests/json-ld-api/" + expect_path).binary(),
            )
            let expected_value = match @jsonld.parse_json(expect_text) {
              Ok(v) => v
              Err(_) => fail("\{id}: expected 解析失败")
            }
            let ours = diag_json_str(
              @test_support.canonical_for_suite(compacted),
            )
            let expected = diag_json_str(
              @test_support.canonical_for_suite(expected_value),
            )
            if ours != expected {
              if !@test_support.isomorphic_for_suite(compacted, expected_value) {
                fail(
                  "\{id}: compact 对拍不一致\n  ours=\{ours}\n  expect=\{expected}",
                )
              }
            }
          }
      }
    } else {
      deferred.push(id)
    }
  }
  // 留册 1 例 = #t0038（specVersion json-ld-1.0）：其 expected（title:/value）为
  // 1.0 压缩算法遗留形态，1.1 处理器行为已变（JSON-LD 1.0 勘误）——如实产全 IRI
  // （权威 oracle #tp001，与 #t0038 同以 processingMode 1.0 运行）；参考实现
  // jsonld.js 对 specVersion=1.0 的 compact 例整体跳过。定性 = **版次越界排除**
  // （非缺口非分叉），证据三件见 spec.md §8.91.1。
  assert_eq(deferred.length(), 1)
  assert_eq(plain.length(), 246)
  // 复核面自报行（J4；suite-review.txt 抽取源——勿改格式）
  println(
    "[compact] entries=\{sequence.length()} plain=\{plain.length()} deferred=\{deferred.length()}",
  )
}
