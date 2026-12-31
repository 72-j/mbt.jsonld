///|
/// Expansion 接口 —— 手写实现（树递归）
/// 契约面与 jsonld_gen.toml 的 handler_hook 一一对应（接口一致门
/// `interface_gate_wbtest.mbt` 校验住：trait 方法改名 ⇒ 门红）。
/// 行内关键字臂（@language/@direction/@list/@set/@graph/@reverse/@nest/
/// @included/@index）在 `expansion_body.mbt` 的 expand_object/helper 处理，
/// 不再声明 pending 占位 trait 方法（对应 TOML 行无 handler_hook）。
#warnings("-unused_value")
priv trait Expander {
  /// 展开一个 element（递归入口）
  fn expand_element(
    Self,
    active : ActiveContext,
    element : JsonValue,
    active_property : String?,
    options : JsonLdOptions,
  ) -> Result[ExpandedValue?, JsonLdError]

  /// 展开一个 value（@value 处理）；None = 标量展开为空（null）
  fn expand_value(
    Self,
    active : ActiveContext,
    value : JsonValue,
    active_property : String?,
  ) -> Result[ExpandedValue?, JsonLdError]

  /// 展开数组：逐元素处理（滤 null），步骤图无环——元素循环在钩子内
  fn expand_array(
    Self,
    active : ActiveContext,
    items : Array[JsonValue],
    active_property : String?,
    options : JsonLdOptions,
  ) -> Result[ExpandedValue, JsonLdError]

  /// 非关键字键（term）展开：属性位语义——返回该属性的值数组（滤 dropped；
  /// 空数组 = 属性丢弃）。datatype coercion / 节点引用判定在此
  fn expand_term(
    Self,
    active : ActiveContext,
    term : String,
    value : JsonValue,
    active_property : String?,
    options : JsonLdOptions,
  ) -> Result[Array[ExpandedValue], JsonLdError]

  /// value object 归一：@value 形态、@type/@language/@direction 归位
  fn postprocess_value(Self, active : ActiveContext, value : ExpandedValue) -> Result[
    ExpandedValue,
    JsonLdError,
  ]
}
