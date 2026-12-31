///|
/// 标准 expansion 装配层（手写树递归；ADR-JL-4 纯函数，ActiveContext 不可变）。
/// 按关注点拆分：`iri_rules.mbt`（IRI 规则）/ `context_processing.mbt`（context 处理）/
/// `term_definition.mbt`（term 定义）/ `container_map.mbt`（容器映射）/
/// `expansion_body.mbt`（expansion 主体与关键字臂）/ `frame.mbt`（framing）。
/// 行内关键字臂（@language/@direction/@list/@set/@graph/@reverse/@nest/
/// @included/@index）在 `expansion_body.mbt` 的 expand_object/helper 处理，
/// 不再有 pending 占位 trait 方法；关键字路由表的对应行无 handler_hook。
/// coercion 覆盖形态 A（显式 @type → datatype）；形态 B（@id coercion）/
/// 形态 C（@json）超面。

///|
priv struct StandardExpander {}

///|
/// 显式升格（const §5 同款纪律）——仅列被 Type::method / 引擎形式调用的方法
extend StandardExpander with Expander::{
  expand_element,
  expand_value,
  expand_array,
  expand_term,
}
