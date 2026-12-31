///|
/// JSON-LD 处理阶段的错误（derive(Eq, Debug)——assert_eq Result 需错误型
/// 实现 Eq/Debug；变体全 String 包装，结构性成立）
#derive(Eq, Debug)
pub(all) enum JsonLdError {
  Syntax(String) // JSON 文本语法错误（解析层包装）
  InvalidContext(String) // context 处理失败
  InvalidIri(String) // IRI 展开失败
  InvalidValue(String) // @value 形态非法
  InvalidList(String) // @list 形态非法
  Unsupported(String) // 未实现/不在范围/资源上限（非 spec 语法错）
  ContextOverflow(String) // 远程 context 链深超限（己批——REC 4.1.2 步 5.2.3）
  // HTML 面（REC 9.5——JSON-LD 1.1 API REC 错误码实名循包内先例）
  LoadingDocumentFailed(String) // 输入文档装载失败（fragment 未命中 / 无 JSON-LD script）
  InvalidScriptElement(String) // JSON-LD script 内容非合法 JSON（REC 9.5.2）
}

///|
/// [0079]：Eq/Debug 的隐式方法晋升弃用警告——extend 双清（显式晋升
/// 只保留需要的成员）
pub extend JsonLdError with Eq::{not_equal, equal}

///|
pub extend JsonLdError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 错误文案（单点；CLI / README 插值共用）
pub fn JsonLdError::message(self : JsonLdError) -> String {
  match self {
    Syntax(text) => "syntax: \{text}"
    InvalidContext(text) => "invalid context: \{text}"
    InvalidIri(text) => "invalid IRI: \{text}"
    InvalidValue(text) => "invalid value: \{text}"
    InvalidList(text) => "invalid list: \{text}"
    Unsupported(text) => "unsupported: \{text}"
    ContextOverflow(text) => "context overflow: \{text}"
    LoadingDocumentFailed(text) => "loading document failed: \{text}"
    InvalidScriptElement(text) => "invalid script element: \{text}"
  }
}

///|
impl Show for JsonLdError with fn output(self, logger) -> Unit {
  logger.write_string(self.message())
}

///|
pub extend JsonLdError with Show::{output, to_string}

///|
/// 处理选项（对应 expansion 的 options）
pub(all) struct JsonLdOptions {
  base : String? // 文档基 IRI
  expand_context : JsonValue? // 外部 context（可为空）
  processing_mode : ProcessingMode
  /// 远程 context 装载器（己递归 scoped 批——REC 4.1.2 步 5.2.5）：入参 = core
  /// 解析后的绝对 context URL，返回 = 文档原文 / 错误消息。core 包无 fs，IO
  /// 由调用方注入；None + string context → Unsupported（红非静默）。同步闭包
  /// ——expand_document 保持同步。fn 字段不可派生 Debug，故本结构不再 derive
  load_context : ((String) -> Result[String, String])?
  /// toRdf 面（spec §8.36）：@direction 序列化模式。None = 方向弃；
  /// "i18n-datatype" = ^^<i18n#lang_dir>；"compound-literal" = bnode +
  /// rdf:value/language/direction 三元组组
  rdf_direction : String?
  /// toRdf 面：广义三元组放行——谓词位 bnode（#t0118/#te075）
  produce_generalized_rdf : Bool
  /// compaction 面（spec §8.41）：数组塌缩（单值数组解包）——REC 默认
  /// true；compact suite 的 compactArrays=false 件（×3）保数组形
  compact_arrays : Bool
  /// compaction 面：IRI 相对化（base 前缀剥除）——REC 默认 true；
  /// compactToRelative=false 件（×1）保绝对词面
  compact_to_relative : Bool
  /// framing 面（spec §8.96 帧旗矩阵）：frame 文档保形展开（framing
  /// 旗/@default 对象/通配 pattern 过展开不弃）。REC JsonLdOptions/frame-
  /// Expansion 缺省 false；frame_document 内部对 frame 展开置 true，输入
  /// 展开恒 false
  frame_expansion : Bool
  /// framing 面（spec §8.99）：顶层 @graph 包裹显式放行——REC
  /// JsonLdOptions/omitGraph 缺省 false（恒包裹）；true ⇒ 单节点不包裹
  /// （tg001 manifest 件）
  omit_graph : Bool
  /// fromRDF 面（spec §8.130）：native 词形还原（integer/double/
  /// decimal/boolean）——REC 缺省 false
  use_native_types : Bool
  /// fromRDF 面：rdf:type 保留属性形——REC 缺省 false
  use_rdf_type : Bool
}

///|
/// 选项默认值（REC JsonLdOptions 缺省：base/expand_context/load_context/
/// rdf_direction=None，processing_mode=JsonLd11，compact_arrays/
/// compact_to_relative=true，其余 false）。
pub fn JsonLdOptions::default() -> JsonLdOptions {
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
/// [0079] 消警：Eq/Debug 派生显式升格
pub extend JsonLdQuad with Eq::{not_equal, equal}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
pub extend JsonLdQuad with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Eq/Debug 派生显式升格
pub extend RdfLiteral with Eq::{not_equal, equal}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
pub extend RdfLiteral with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Eq/Debug 派生显式升格
pub extend RdfTerm with Eq::{not_equal, equal}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
pub extend RdfTerm with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
#warnings("-unused_value")
extend ExpandedLiteral with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
#warnings("-unused_value")
extend ExpandedValue with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
#warnings("-unused_value")
extend ExpandedNode with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// [0079] 消警：Debug 派生的 to_repr 显式升格
pub extend ProcessingMode with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 处理模式：json-ld-1.0 / json-ld-1.1
#derive(Debug)
pub(all) enum ProcessingMode {
  JsonLd10
  JsonLd11
}

///|
/// 展开后的节点对象（树递归的中间态；字段按当前覆盖面完整列出）
#derive(Debug)
priv struct ExpandedNode {
  /// 节点标识（@container @id 映射批起为 mut：条目无 @id 时由 id map 索引写入——
  /// REC "if item does not have the entry @id, add …"，#tm001/#tm005 oracle）
  mut id : String?
  types : Array[String]
  properties : Array[(String, Array[ExpandedValue])]
  reverse_props : Array[(String, Array[ExpandedValue])] // @reverse 映射（reverse 批）
  /// mut（F2 同 id 预合并——首见对象原地并集图内容）
  mut graph : Array[ExpandedValue]? // 节点位 @graph（文档级批——t0020 保留 / t0009 顶层表面化）
  // Included Blocks（@included 纯形批——in01-in04 oracle：@included 作为节点
  // 对象键渲染，非顶层拼接；嵌套 included 随序列化递归自展）
  /// mut（F2 同 id 预合并——首见对象原地并集 included）
  mut included : Array[ExpandedNode]?
  /// 节点 @index（@container 映射批：index map 应用——#tc013 oracle：index map
  /// 的键写入条目 @index；值对象位由 ExpandedLiteral.index 承载，见下）
  mut index : String?
}

///|
/// 展开后的值（@value / @list / @set / 节点）
#derive(Debug)
priv enum ExpandedValue {
  Node(ExpandedNode)
  Value(ExpandedLiteral)
  /// index 槽（{@index,@list} 值对象贯通：展开收 index、压缩出
  /// {@list,@index} 形——#t0041 oracle；缺省 None 零扰动存量构造/匹配）
  List(Array[ExpandedValue], index~ : String?)
}

///|
/// @id 显式 null 哨兵（t0122/t0060 批——REC §5.2 IRI 展开：keyword 形非关键字
/// `@1*ALPHA` 返回 null「reserved for future use... ignored」）：@id 值命中时
/// 节点保留、id 位以**字面 null** 序列化（t0122 oracle：{"@id": null}）。
/// 空串不可能是合法展开 IRI/bnode——哨兵无碰撞面。
const EXPLICIT_NULL_ID : String = ""

///|
/// 展开后的字面量
/// datatype = @type（IRI）；数值/布尔字面量以词形入 value（xsd 词形挂 toRDF 面）
#derive(Debug)
priv struct ExpandedLiteral {
  mut value : String
  mut datatype : String?
  mut language : String?
  mut direction : String?
  /// 原始标量（number/bool 保形用；string 为 None——序列化时按词形输出）
  mut raw : JsonValue?
  /// 值对象 @index（@index mapping 批——#t0036 oracle：index map 的字面量条目写
  /// `@index`；已有 @index 保留）
  mut index : String?
  /// Included Blocks 于值对象位保形（#tin05 oracle：值对象内 @included 不弃，
  /// 内层照节点对象展开——展开后随字面量携带，序列化还原 "@included" 键）
  mut included : Array[ExpandedNode]?
}

///|
/// RDF 字面量（结构化词项；value 为未转义词形）
#derive(Eq, Debug)
pub(all) struct RdfLiteral {
  value : String
  datatype : String?
  language : String?
}

///|
/// RDF 词项（结构化；Iri 为裸 IRI，BlankNode 为不含 `_:` 的标签）
#derive(Eq, Debug)
pub(all) enum RdfTerm {
  Iri(String)
  BlankNode(String)
  Literal(RdfLiteral)
}

///|
/// RDF 四元组（结构化词项；graph=None = 默认图）。opaque 类型：
/// 字段经访问器读取，N-Quads 文本经 `to_nquads()` 输出。
#warnings("-pub_struct_all_private")
#derive(Eq, Debug)
pub struct JsonLdQuad {
  priv subject : RdfTerm
  priv predicate : RdfTerm
  priv object : RdfTerm
  priv graph : RdfTerm?
}

///|
pub fn JsonLdQuad::subject(self : JsonLdQuad) -> RdfTerm {
  self.subject
}

///|
pub fn JsonLdQuad::predicate(self : JsonLdQuad) -> RdfTerm {
  self.predicate
}

///|
pub fn JsonLdQuad::object(self : JsonLdQuad) -> RdfTerm {
  self.object
}

///|
pub fn JsonLdQuad::graph(self : JsonLdQuad) -> RdfTerm? {
  self.graph
}

///|
/// RDF 字面量值转义（N-Quads）
fn rdf_escape_literal(value : String) -> String {
  let out = StringBuilder()
  for ch in value {
    match ch {
      '\\' => out.write_string("\\\\")
      '"' => out.write_string("\\\"")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// RDF 词项 → N-Quads 词面
pub fn RdfTerm::to_nquads(self : RdfTerm) -> String {
  match self {
    Iri(iri) => "<\{iri}>"
    BlankNode(label) => "_:\{label}"
    Literal(lit) => {
      let base = "\"" + rdf_escape_literal(lit.value) + "\""
      match lit.language {
        Some(lang) => base + "@" + lang
        None =>
          match lit.datatype {
            Some(dt) => base + "^^<" + dt + ">"
            None => base
          }
      }
    }
  }
}

///|
/// 四元组 → 单行 N-Quads（含终止 ` .`）
pub fn JsonLdQuad::to_nquads(self : JsonLdQuad) -> String {
  let head = self.subject.to_nquads() +
    " " +
    self.predicate.to_nquads() +
    " " +
    self.object.to_nquads()
  match self.graph {
    Some(g) => head + " " + g.to_nquads() + " ."
    None => head + " ."
  }
}
