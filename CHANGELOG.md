## 未发布

### 变更（Breaking）

- **API 收口**：公共面仅保留高层入口 + 稳定数据类型（`JsonValue` / `JsonLdOptions` /
  `JsonLdError` / `JsonLdQuad` / `RdfTerm` / `RdfLiteral` / `HtmlScriptSource` /
  `ProcessingMode` / `C14nHashAlgorithm` / `JcsError`）；上下文、展开 AST、
  `ContextFlags` / `ContainerType` / `LanguageMember`、`StandardExpander`、内部 traits、
  `JsonLdStep` 与路由表转为包内私有（继续由 wbtest 直测）。
- **suite helper 迁移**：`json_canonical` / `canonical_for_suite` /
  `isomorphic_for_suite` 迁至 `thy1016/jsonld/test_support` 子包，库根不再导出。
- **占位桩收口**：keyword_dispatch 的 9 行行内关键字臂（@language/@direction/@list/
  @set/@graph/@reverse/@nest/@included/@index）从 TOML/gen 去掉 `handler_hook`
  （`handler=None`）；删除 `Expander` trait 的 9 个 pending 占位方法及
  StandardExpander/mock/测试引用；j4 分叉账改钉 `handler is None`。
- **JsonLdQuad 结构化 RDF 词项**：`JsonLdQuad` 改为 opaque 类型，配套
  `subject()` / `predicate()` / `object()` / `graph()` 访问器与 `to_nquads()`；
  新增 `RdfTerm`（`Iri` / `BlankNode` / `Literal(RdfLiteral)`）及
  `RdfTerm::to_nquads()`；toRDF 内部直接发射结构化词项，不再让 N-Quads 字符串拆解
  成为事实上的公共 API。

### 重构（无行为变化）

- **源码按关注点拆分**：`expand_standard.mbt`（原 5469 行）拆为 `iri_rules.mbt` /
  `context_processing.mbt` / `term_definition.mbt` / `container_map.mbt` /
  `expansion_body.mbt` + 既有 `frame.mbt` / `compact_standard.mbt`；`to_rdf.mbt`
  拆出 `jcs.mbt`。`expand_object`（1214→770 行）、
  `process_expanded_term_definition`、`process_context`、`compact_node_jv`、
  `frame_invoke`（537→197 行）等超长函数抽取局部 helper；行为与套件读数不变
  （native/wasm 557/557）。
- **契约/注释涟漪清理**：`lookup_term` 未命中改 `InvalidValue("term not defined")`
  （去掉最后一个 Unsupported 占位；产品 `expand_iri` 内联查表不依赖该 hook 的
  未命中路径）；契约烟雾测试更名并改为真实行为断言；同步 `iri_rules` /
  `context_processing` / `to_rdf` / `types` 中已落批的过时注释，以及
  `AGENTS.md` 死账口径（237→249/13 文件）。

### 修正

- **顶层标量/嵌套数组边界**：`expand_element` / `expand_value` 返回 `Option`
  （null/丢弃语义显式化，Breaking）；顶层嵌套数组递归展平，顶层布尔/null/标量
  不再返回 `Unsupported`（REC 5.1.1 无 active property 标量丢弃）。
- **非有限数门**：`parse_json` 解析边界拒绝 NaN/±Inf（如 `1e9999`），
  保证 `parse_json → render_json` 恒产合法 JSON；`jcs_serialize` 仍拒绝程序化
  直构的 `Number(Infinity)`。
- **错误面**：`JsonLdError` / `JcsError` 增加 `message()` 与 `Show` 实现，
  README 错误插值示例可编译。
- **选项面**：新增 `JsonLdOptions::default()`（REC 缺省）；CLI 与 quickstart
  改用默认值 + 按需覆写。
- **CLI**：错误路径改用 `@env.exit(1)`（非零退出码），错误与 JCS 拒绝走 stderr，
  stdout 保净。
- **文档/CI**：README 测试计数与 `suite-review.txt` 对齐（1444 = plain 1443 +
  deferred 1）；`spec.md` §1 范围更新为现行交付面；CI 恢复 `moon fmt --check` 门。
- **覆盖率棘轮换带**：冷口径复测 **249** 未覆盖行（13 文件，258→249 Δ−9 系清理 9 个
  占位桩；旧 235 阈上调并记卷 `coverage-baseline.txt` / review §1.1 / spec §9.4 /
  consistency-baseline）；同步源码拆分后的文档行号锚与 CLI 退出码/数模型边界注记。

## 0.1.6（2026-12-25）

- **CI 减负**：static 作业并入 ubuntu 腿省一条整机 + wasm 档收 ubuntu 单证
  （OS 无关语义）+ 原生依赖安装全撤（构建图零 TLS 面实证：openssl 三系承主仓
  cargo-cult，gcc/clang 跑步机预装，Windows 留 msys2 gcc）——读数 -29% 跑步机
  秒 / -37% 计费秒。
- **CI 触发面收紧**：push 限 branches 根除旧 tag 重推再 CI 撞链漂移假红
  （v0.1.4 unused_package[0029] 实证；tag 腿纯冗余已 master 覆盖）+
  known_good 拨 0.1.20261126 + 钉版通道死账注。库面零变化（纯 CI/docs 收口版）。

## 0.1.5（2026-12-05）

官方套件版本推进（ffdb326 → fd4f7eb）+ 语言标签良构收紧两役。

### 修正

- **默认 @language/@direction 穿 scoped context 继承（套件 #tdi13，expand/
  toRdf 双面）**：`process_context` 对默认语言/方向起手置空——REC 4.1.2 步 2
  "Initialize result to the result of cloning active context" 要求随克隆
  继承（与 @vocab/@base 同语义）；此前 scoped/嵌套 context 未声明
  @language/@direction 时外层默认被吞（嵌套字面量丢 @language/@direction；
  toRDF 面丢 i18n 方向数据类型）。改为起手继承 active context，显式 null
  清除/串覆盖由既有两臂承担。
- **空数组值 IRI 压缩候选选取（套件 #t0115）**：属性值为空数组时，@list
  容器 term 不再入选键位（REC 6.2 IRI Compaction 对非 map 值的 containers
  不含 @list）；exact term 褫夺后前缀步撞词守门拦下 compact 形
  （candidate 为在册 term 且 value 非 null 无豁免）⇒ 属性保全形 IRI。
- **toRDF 语言标签良构收紧（RFC 5646 文法轴）**：`nq_valid_langtag` 旧
  RFC 3066 形松段判定收严为 BCP47 §2.2.9 well-formed 全文法（grandfathered
  26 清单/extlang 位/variant 形/扩展段/privateuse 内容域——七欠严族收口）；
  不良构语言标签的三元组仍按 REC §8.2.2 静默丢弃。对拍基准 =
  wooorm/bcp-47 2.1.1（92 正例全过 + 3130 例镜像×活 oracle 互证）。

### 套件版本推进

- W3C 官方套件快照 ffdb326 → fd4f7eb（w3c/json-ld-api main，2026-11-18）：
  换件 19（新罐 5 条全收：expand #t0132/#t0133/#tdi13、toRdf #tdi13、
  compact #t0115——上游 #t0133 重复条目疣照收）、SHA256SUMS 再钉 3079 全绿。
  面读数：expand 389/389、toRdf 468/468、compact 246 plain + 1 版次越界
  留册（#t0038）、frame 92、flatten 58、fromRdf 54、html 50、canon 86。

## 0.1.4（2026-11-06）

JCS（RFC 8785）勘误役：两处规范违反修正 + 判别罐补位。

### 修正

- **键序 = UTF-16 码元序（§3.2.3）**：`jcs_serialize` 键排序原按 Unicode
  码点序——非 BMP 键（代理对首码元 0xD800..0xDBFF）与 U+E000..U+FFFF 段
  反序（RFC 8785 例：😀 U+1F600 应居 U+FB33 前，码点序则反）。改按
  UTF-16 码元序（与 ECMAScript `Array.sort` 同律），新增判别罐
  （😀/דּ 字对——码点序即红）。#tjs13 语料键集两序同序不判别，旧罐漏检。
- **非有限数拒绝（§3.2.2.3）**：`1e9999` 输入经 core json 饱和成
  `Number(Infinity)`，原序列化输出非法词形 `"Infinity"`。现序列化面
  拒绝：新错误型 `JcsError::NonFinite`，`jcs_serialize` 签名升
  `-> String raise JcsError`（Breaking——调用方补 catch）；toRDF 链
  内嵌 @json 字面量遇非有限数整体报 `JsonLdError::InvalidValue`
  （不产含 Infinity 的 quad）。探针实证：core json 对 1e9999 饱和成
  `Infinity` 流经全链（解析面不拒），拒绝点收在序列化面（RFC 管辖位）。

## 0.1.3（2026-10-31）

文档面版本：README「测试与验证」补 quicktest 数据集守恒机说明（守恒律双
口径、状态机形态、跑法与读数）；对外 API 与行为零变化。

## 0.1.2（2026-10-31）

工程面版本：新增 quicktest 随机状态机测试件（**数据集守恒律机**）——pbtgen
QuickMachine 三面 TOML（`quicktest/`）生成骨架 + P0 接框架真面；对外 API 零变化。

### 新增（测试面）

- **`quicktest/` 数据集守恒机**：Empty→Seed→Ledgered 状态机，Ledgered 环上
  `AppendQuad`（载荷选 quad 池）+ `Roundtrip`；被测性质 = 守恒律双口径——
  ①字面集守恒（`to_rdf(from_rdf(台账))` 键集 == 台账键集，bnode 标签键面规约）
  ②图同构守恒（两轮 `from_rdf` 产物 `isomorphic_for_suite` 同构，bnode
  结构身份保真）。随机 60 例 + 固定脚本回归基线（含重复追加挡板见证）+
  单例覆盖门；固定守恒罐四件（Seed 基线 / 全池含 bnode / 重复防御 /
  模型-系统双执行同步）。
- **模块依赖**：`moonbit-community/quickcheck_statemachine@0.0.1` +
  `moonbitlang/quickcheck@0.15.1`（仅 quicktest 测试面消费，产品面零涟漪）。

### 口径

- 台账集合语义：`valid` 在生成期挡重复追加（模型镜像池索引集）；quad 池
  6 条与 `ref_id_range` 一对一（IRI 宾词 / 朴素字面量 / 语变 / 型标 /
  bnode 主词 / bnode 宾词）。
- 读数：native 与 wasm 各 548/548（含 quicktest 13 例）；产品 `.mbti`
  零漂移。

## 0.1.1（2026-10-09）

发布合规修正版：JCS 能力兑现宣称（真 RFC 8785 序列化出口晋 pub）+ CLI 换线 +
语料锁版修锁；评审役四面全绿 + 发布合规八道门收口（详见 `review.md` §1.4/§1.5）。

### 新增 API

- **`jcs_serialize`**：JCS（RFC 8785）规范化序列化直出——键 Unicode 码点序、
  字符串转义 §3.2.2.2、数值词形 = ECMAScript `Number::toString`
  （本体经 #tjs01~23 oracle 全绿）。

### 修正

- **CLI `json-canonical` 接真 JCS**：0.1.0 经 `json_canonical`（对拍归一器，
  键长度序）误称 JCS——现改接 `jcs_serialize`，输出码点序。
- **`json_canonical` 定位改口**：重定位为对拍归一器（比对用，非 JCS）；
  README 四处与 quickstart 第 7 节同步。
- **语料锁版修锁**：`rdf-canon/manifest.csv` 出生错配（自 J7 入树未变而
  SHA256SUMS 记数不符）——同笔修锁，复验 **3068/3068 OK**。

### 勘误（0.1.0 补遗）

- 0.1.0 CHANGELOG 漏列 `jsonld_keyword_route`（单数，init 既有）。
- 0.1.0「全量选项面」实列 11/12——`JsonLdOptions.expand_context` 漏列。
- 0.1.0「语料 SHA256SUMS 锁版 2626 件」系 J0 单套件旧口径，实为 **3068 件**
  （json-ld-api / json-ld-framing / rdf-canon 三套件）。
- 0.1.0「JCS（RFC 8785）规范化 JSON」宣称失实，本版兑现（见上）。

### 测试与质量

- 八面套件 **1438 条**（plain 1437 + deferred 1，`suite-review.txt` 单一来源）
  不变；总测试 **535** 全绿 + deny-warn。
- 覆盖率棘轮 ≤ **235** 只降不升（役C5 换带，`coverage-baseline.txt`）。
- 性能役 P1 定稿：十场景回归门 + scoped_heavy COW 回归门
  （`perf-baseline.txt`，开局 17.9s → 全场景 ≤190ms）。

## 0.1.0（首发，2026-10-06）

JSON-LD 1.1 通用库首个发布版：expand / compact / flatten / frame / toRDF /
fromRDF 六算法全链 + RDFC-1.0 数据集规范化 + JCS（RFC 8785）规范化 JSON +
HTML `application/ld+json` 脚本抽取 + 命令行薄壳（`cmd/main`，八命令）。

### 新增 API

- **六算法入口**：`expand_document` / `compact_document` / `flatten_document`
  （上下文可选参）/ `frame_document` / `to_rdf_document`（→ `JsonLdQuad`，
  N-Quads 形术语）/ `from_rdf_document`（N-Quads 文本输入）。
- **`JsonLdOptions` 全量选项面**：`processing_mode`（1.0 / 1.1）、`base`、
  `load_context`（远程上下文同步注入回调——库内不做网络 I/O）、`rdf_direction`、
  `produce_generalized_rdf`、`compact_arrays`、`compact_to_relative`、
  `frame_expansion`、`omit_graph`、`use_native_types`、`use_rdf_type`。
- **规范化面**：`rdfc10_canonicalize_with_hash`（RDFC-1.0，Sha256 / Sha384
  双档，规范化形 + 空白节点哈希表）；`json_canonical`（JCS，RFC 8785）+
  `render_json`（带转义门的序列化出口）。
- **自带 JSON 解析**：`parse_json` / `JsonValue` AST（产品面仅依赖 MoonBit
  标准库）。
- **HTML 集成**：`html_script_source`（`<script type="application/ld+json">`
  抽取）。
- **强类型错误面**：`JsonLdError` 九变体（`derive(Eq + Debug)`，可 match 分型）。
- **套件辅助与自省**：`canonical_for_suite` / `isomorphic_for_suite`（官方比对
  语义：数组默认无序、唯一例外 `@list` 保序）；`jsonld_iri_routes` /
  `jsonld_keyword_routes`（词表路由自省）。
- **命令行薄壳**：`cmd/main` 可执行包（`moon run cmd/main -- <command> …`）——
  八命令 expand / compact / flatten / frame / to-rdf / from-rdf / canonicalize /
  json-canonical，选项 `--base` / `--mode` / `--hash`；错误文案走 stderr，不接
  网络（上下文一律本地文件）。库 pub 面零变化。

### 语义要点

- 词表路由 / IRI 展开由**表数据驱动**（生成器面在主仓 `fsm/jsonld_gen`，
  本仓只留产物 `gen.mbt` + 手写库面）；展开/压缩语义对齐 JSON-LD 1.1 API
  （含 `@import` / `@propagate` / `@protected` / scoped context / base direction）。
- `@context` 溢出防护：上下文链深度限 32（REC 4.1.2），超限报
  `ContextOverflow`。

### 测试与质量

- W3C json-ld-api / json-ld-framing / rdf-canon 三套件八面 **1438 条**
  （plain 1437 + deferred 1；唯一留册 `compact #t0038` = 版次越界排除[设计]，
  见 `review.md` §1.2）；语料 `SHA256SUMS` 锁版（2626 件）。
- 覆盖率棘轮：未覆盖行数 ≤ 608 只降不升（2026-10-06 复测 606）。

### 设计边界（圈外 = 设计裁定，非缺口）

- 远程文档抓取（remote-doc）不做内置网络 I/O（`load_context` 注入）。
  定位裁定全证据链见 `spec.md` §9。

### 工程

- 本版以独立模块 `thy1016/jsonld` 首发（生成器面归主仓，见 `moon.mod` 头注）。
- **可运行示例**：`examples/quickstart`（六算法 + JCS 全链走览；依
  `moonttl/src/examples` 制——main 只留进程入口，本体进测试宿主冒烟）。
