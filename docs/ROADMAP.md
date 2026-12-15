# Reku 路线图（四阶段，可独立交付）

> 配套设计见 `DESIGN.md`。每阶段独立可用，交付即验证。

## Phase 0：RakuAST 类型节点 API 探测（半天）✅ 已完成（2026-12-14）

产出 `docs/phase0-notes.md` + `tools/probes/type-api-probe.raku`（全绿）
+ 输出存档。原始验证清单（六项全部有定论，失败点登记见 notes §6）：
- `RakuAST::Parameter.type` 能否静态拿参数标注（含 :D/:U 后缀、subset）
- `RakuAST::VarDeclaration::Simple` 的 type/约束/initalizer 形态
- `RakuAST::ApplyInfix` 赋值左右侧、`Call::Method` 接收者链提取
- multi 候选：`RakuAST::Multi` 形态、`only`/`proto`/`multi` 区分
- 类型格运算：静态 `~~` 可比性（`Int ~~ Mu`、`Int:D ~~ Int`、subset vs 基类）
- 失败点登记（不假装完备）

**验收**：笔记 + 最小探针脚本入库 `tools/probes/`。

## Phase 1：Reku::Types 单文件推断（2–3 天）

Symbols（词法/包作用域符号表）+ Types（类型格）+ Infer（表达式→类型）。

**交付**：`reku types --reveal 文件`（`--reveal` 打印每个注解点推断出的类型）。

**验收**：Reku 自库 + Duckula（109 文件）reveal 抽查；无注解代码零输出
（渐进契约）。

## Phase 2：检查器（3–4 天）

五检查点（assign/arg-type/return-type/no-method/multi-no-match）+
错误码 + 三档严格度（默认/--strict/--strict-all）+ baseline 棘轮。

**交付**：`reku types [--strict] [--baseline|--write-baseline] [路径]`。

**验收**：对拍测试套件（静态说错 ⟺ 运行时真错，双向）+ 误报率审计
（raku-pm + Duckula 全语料零误报）。

## Phase 3：跨文件 Stubs（2–3 天）

`Reku::Stubs`：解析依赖模块源码 AST → 公开 API 签名 JSON →
`.typecache.json`（hash 未变直接用缓存）。

**交付**：跨文件调用检查；缓存命中验证（二跑显著快于首跑）。

## Phase 4：fmt/lint 迁移 + CLI + 门禁（2–3 天）

- `Reku::Fmt` / `Reku::Lint` 迁移（要点见 DESIGN.md §3）
- `Reku::CLI`：`reku check|fmt|lint|types`，flag 面（--jobs/--baseline/
  --staged/--strict/--indent/--width）对齐 raku-pm 手感
- `--staged` 钩子模式 + baseline

**交付**：`reku` 可执行；raku-pm 现有测试在 Reku 侧全绿；Duckula 语料
对拍回归。

## Phase 5（远期）：LSP 接入

常驻 + 增量：诊断复用 lint/types 规则引擎、format-on-save 接 fmt、
reveal 悬浮提示。typecache 是增量地基。官方接管 RakuNavigator 的
评估届时进行。

> 1.0.0 已定型（四阶段 + 门禁体系 + 全语料真实审计）。Phase 5 是唯一的
> 大方向遗留，3+ 月量级，建议等 RakuAST 6.e 稳定后再启动（类型节点 API
> 仍在演进，already-exported 局限也可能随编译单元重置 API 解除）。

## 版本锚点

| 版本 | 内容 |
|---|---|
| 0.1.0 ✅ | Core 地基（SourceFiles + Parse，15 断言） |
| 0.2.0 ✅ | Phase 0–1：types --reveal 单文件推断 |
| 0.3.0 ✅ | Phase 2：检查器 + 三档 + baseline |
| 0.4.0 ✅ | Phase 3：Stubs + typecache |
| 0.5.0 ✅ | Phase 4：fmt/lint 迁移 + reku CLI |
| 0.5.1 ✅ | t/05 夹具 [ %(...) ] 摊平坑修复 + 结构回归断言 |
| 0.6.0 ✅ | 语料回归 + 预提交钩子 + 16 条误报清零 |
| 0.6.1 ✅ | lint 子进程崩溃不炸整轮 + Var::Package .name 坑 + corpus lint 串行 |
| 1.0.0 ✅ | 生产质量定型：fork 版真实语料审计（Duckula 70 / raku-pm 149 文件零诊断）+ 门禁体系完整 + 六套 117 断言 |
