# 交接清单（HANDOFF）

## 最新状态（v1.25.1，2026-12-22，文档 patch）

> 本节为最新状态；下方“项目状态（v0.1.0）”为早期历史存档，勿据此判断现状。

- **工具链手册入口（v1.25.1）**：跨 7 仓《Raku 工具链使用手册》
  （Datum 仓 `docs/TOOLCHAIN-MANUAL.md`：
  https://gitee.com/skyter10086/datum/blob/main/docs/TOOLCHAIN-MANUAL.md）
  已在 `README.md`「相关文档」段落出；`docs/6E-MIGRATION-GUIDE.md` 适用版本改为
  `1.24.0+（当前 1.25.1）`。

- **K1 外部 Top 150 扫描**：`docs/ecosystem-top150-manifest.tsv` +
  `docs/ECOSYSTEM-TOP150-SCAN-REPORT-2026-12-22.md`（1,850 文件解析 68.81%，
  roundtrip 94.58%，报告已标注环境类失败与偏差校准）。子进程修复已进主干：
  migrate 目录模式项目 `lib/` 以 `-I` 编译期传入子进程；子进程管道统一 `:enc<utf8-c8>`；
  `t/16-migrate.rakutest` 新增第 15/16 节回归（207 断言，全绿）。
- **K2 known-fail 清理**：`docs/AST-KNOWN-FAIL-TRIAGE-2026-12-22.md` 将 3 条归并 2 个
  Rakudo DEPARSE 上游缺陷（RK-1 `\::`、RK-2 `%%`）；Reku 自身改字符串拼接规避 RK-1，
  `tools/corpus-ast-known-fail.txt` 仅剩外部 raku-pm 1 条；新增
  `t/35-ast-known-fail.rakutest`（清单约束 / 自身严格 roundtrip / 上游最小复现，全绿）。
- **K3 选型**：`docs/FAULT-TOLERANT-PARSER-SELECTION-2026-12-22.md`（tree-sitter-raku 与
  Raku++ 均不宜作容错解析层，留在 RakuAST 做语句级恢复）。
- **K4 草案**：`docs/WAVE1-SMOKE-DRAFTS-2026-12-22.md`（跨项目 4 条 smoke，仅草案未执行）。
- **lint-baseline.json 已刷新（2026-12-22）**：由 v1.19.0（649 条，2026-12-18）重录到
  v1.25.0（767 条），收编 1.20–1.25 累积的 145 条历史存量（143 prefer-bind +
  2 bind-then-write，15 文件；归因证实为历史欠账，非 Wave 1 引入）。`lint . --baseline --json`
  现 ok=true、findings=0、baselined=1080；以后改动新增建议需 `--write-baseline` 重录。
- 版本：`META6.json` = `README 当前版本` = `Changes` 顶条 = **1.25.1**。

下一步候选：① 语句级容错解析原型（RakuAST 上 `try` 语句块恢复）；② 执行 K4 smoke 并回收；
③ RK-1/RK-2 上游修复后更新 t/35 与 triage 文档。

---

> 新会话从这里开始。设计定稿 `docs/DESIGN.md`，阶段计划 `docs/ROADMAP.md`。

## 项目状态（2026-12-14）

- **Reku v0.1.0**：Core 地基已交付并推送。
- HEAD = `36fedb7`（docs 三件套提交；本地 = gitee 主仓 = github 镜像，已核对一致）。
- github 镜像 `zby83/Reku` 已推送同步（ls-remote = HEAD=36fedb7；GitHub 仓库名
  大小写不敏感，访问地址带不带 Reku/reku 大小写都指向同一仓）。

## Phase 0 已完成（2026-12-14）

- 探针 `tools/probes/type-api-probe.raku` 全绿（6 段），输出存档
  `tools/probes/README-type-api-probe-output.txt`，结论笔记 `docs/phase0-notes.md`。
- 核心定论：参数/变量类型提取 API 面完备（Type::Simple/Definedness/Subset
  三形态 + where/default/container-type）；赋值判断走 `.infix ~~ Assignment`；
  方法接收者链在 `ApplyPostfix.operand`；`~~` 可当类型格比较器但基类~~subset
  会抛 X::（subset 必须走结构比较）；`::('RakuAST::Xxx')` 动态查找失效（G1）、
  try 块内表达式 sink 丢值（G2）、类级 `.can` 有 ≠ 实调有效（G3）——
  三坑已入笔记 §0。
- 下一步 = Phase 1：`Reku::Types`（Symbols + Types + Infer + `--reveal`），
  落地清单见 phase0-notes.md §7。

## Phase 1 已完成（2026-12-14，v0.2.0）

- `lib/Reku/Types.rakumod`：T（类型格 + accepts）+ Subsets + Symbols +
  Infer（字面量推断 / 赋值双形态 / reveal 去重）。t/02 32 断言全绿。
- 渐进契约验收：Reku 9 + Duckula 109 + raku-pm 199 文件零解析失败零警告
  （驱动 `tools/probes/corpus-reveal.raku`）。
- 新实测 API 知识（已记录 Changes 0.2.0）：returns 在 `sub.traits`
  （Trait::Returns）；无标注参数 type=Type::Setting("Any")；subset 基类
  在 `.traits` 的 Trait::Of（`.of` 是 Nil）；Postcircumfix `.assignee`；
  definite 属性撞 definite 构造器 → 改名 definite-flag；
  `my Int:D $d;` 裸声明本身是编译错（:D 必须带初始化器）。
- 下一步 = Phase 2：检查器（五检查点 + 三档 + baseline），错误码体系。

## Phase 2 已完成（2026-12-14，v0.3.0）

- `lib/Reku/Check.rakumod`：Diag（错误码+1基行列）+ E-ASSIGN/E-RET/E-ARG
  三检查点（no-method 推 Stubs、multi-no-match 推 Phase 3——编译期已拦
  「已知签名+异型直接实参」，检查器增量在**变量间接传参**）。
- `Reku::Check::Baseline`：棘轮快排（指纹=code|行内容，行号漂移免疫）。
- 三档：default/strict（VarSym.annotated 区分标注 vs 推断）/strict-all。
- 验收：t/03 24 断言（含 EVAL 真跑对拍）；321 文件双档零误报。
- 坑新知：`:@array` 传 `has @.x` 摊成 pairs（必须 `:param-types(@list)`
  显式命名）；`!%h{k}:exists` 优先级坑（赋值再取非）。
- 下一步 = Phase 3：Stubs + typecache（跨文件签名 + multi-no-match +
  strict-all + no-method 方法存在性）。

## Phase 3 已完成（2026-12-14，v0.4.0）

- `lib/Reku/Stubs.rakumod`：公开 API 签名提取（our/unit 公开性——实测
  unit module 内裸 sub 外部不可见；multi 组任一 our 候选整组公开；
  proto 组头过滤 nil-only 候选）+ TypeCache（chars+ords 指纹，命中
  elapsed=0 免解析，hash 变重解析）+ 手写 JSON 序列化。
- Check 跨文件：限定调用按末段名查 stubs；E-ARG multi 候选匹配
  （任一候选满足即过，全不满足才报）；strict-all → W-STRICT。
- 验收：t/04 22 断言（四套共 97）；325 文件双档零误报。
- 下一步 = Phase 4：fmt/lint 迁移 + `reku` CLI + 门禁（ROADMAP §Phase 4）。

## Phase 4 已完成（2026-12-14，v0.5.0）

- 迁移落地：Reku::Lint / Reku::Fmt(/Source/Rules/Rule) / Reku::Distribution
  （改名 + 依赖换 Reku::）；bin/reku.raku 四子命令。
- Types 补初始化器类型检查（my Int $t = "s" → E-ASSIGN）。
- **已知局限（勿当 bug 再查）**：unit module + is export 文件在同进程
  format 不动点二次 parse 撞 "already been exported"（编译器进程级导出
  注册表，forget/EXPORT::ALL 清理均不够——fmtchk14 实证）；raku-pm/
  Duckula 全 unit class 不受影响；等 RakuAST 演进。
- 验收：五套 106 断言；333 文件双档零误报；CLI 端到端通。
- 下一步 = 1.0.0 收口：全语料对拍回归强化 + 门禁体系（--staged 钩子接线）
  + 生产定型评估。

## v0.6.0 已完成（2026-12-14）——1.0.0 门禁前夜

- **语料回归可复现**：`raku tools/corpus-regress.raku`（默认 raku-pm+Duckula，
  `--json` 落报告）。**实测 308 文件 types 双档 0 诊断 0 崩溃**。
  ⚠ 0.5.0 的「333 文件零误报」不可复现：旧探针把解析失败静默吞了；
  现口径「崩溃即失败」，本轮借此暴露并修掉 16 条误报。
- 误报清零四类根因（详见 Changes 0.6.0）：父类格/原生互转、本地 multi
  候选集、同名遮蔽放行、驱动绑 `$*PROGRAM`。
- 预提交钩子：`raku tools/install-hooks.raku`（`reku lint --staged`，
  `--remove` 卸载）；已在本仓库安装，坏文件实测阻断。
- `Reku::Fmt` 补 `:staged`（此前被方法 `*%_` 静默吞掉 = 假绿）。
- 验收：六套 119 断言全绿（15+36+30+22+11+5）。
- **0.6.1 修**：lint 子进程崩溃不再炸整轮（await 补 try → parse-error 诊断）；
  `RakuAST::Var::Package` 的 `.name` 是 `RakuAST::Name`（init-aliases 直接
  .starts-with 会炸，duckula t/44 实测）；corpus lint 模式串行（并发共享
  lib/.precomp repo-id 在 Windows 撞 Permission denied）。
- 下一步 = Phase 5 LSP（远期）或直接 1.0.0 定型（剩余：fmt 的 unit module
  二次 parse 局限、Reku 自库 types 因驱动加载模块无法同进程解析——Reku
  自身由 t/ + lint 覆盖）。

## v1.0.0 已完成（2026-12-14）——生产质量定型

> 注：v0.5.1/0.6.0/0.6.1 由用户另一会话并行推进，与本会话的 v1.0.0 收口
> 已合流（Changes/ROADMAP 锚点齐全）。续接前先 `git log` 看外部提交。

- **fork 版真实语料审计**（`tools/probes/corpus-check-fork.raku`，每文件
  一子进程）：Duckula 109（70 checked）+ raku-pm 199（149 checked）
  **零诊断零误报**。⚠ 0.3–0.5 会话内的「333 文件零误报」是假绿
  （G2 sink 丢值吞诊断），本审计是可信口径；同进程多文件 parse 会
  状态污染卡死——子进程是唯一可靠架构。
- **G2 坑精确边界**（**「全仓库已清理」曾被证伪——2026-12-15 又挖出 7 处**）：
  `my $x = try { expr;`<br>`CATCH {} }` → Nil 丢值（sink）；`try { $x = expr }`
  与裸 `try expr`（无 CATCH）→ 正常。**危害最大的实例**：types CLI 的
  slurp+report 双 G2 → 恒 0 条假绿（连带 baseline 结构 bug 被掩盖）；
  Stubs 方法名提取 G2 → typecache 方法签名恒空（假阴性）。**扫描法**：
  `= try { … ; … CATCH` 跨行正则（本轮用 python 扫出全部）。新写 try
  一律赋值进块内。
- 预提交钩子加**版本三处一致性**（META6 ↔ README 版本行 ↔ Changes 最新
  条目，不同步阻断）；README 版本行对齐 1.0.0。
- fmt 幂等回归驱动 + t/06（staged ok 语义 + 幂等断言）。
- 验收：六套 117 断言全绿。
- **剩余已知局限**：unit module + is export 文件同进程二次 parse 撞
  already-exported（Reku 自库 3 文件 fmt 受限，raku-pm/Duckula 不受影响，
  等 RakuAST 演进；`fmt --lenient` 已让 pre-commit 钩子放行这类文件）。
  from-json 全局弃用告警**已修**：改用 JSON::Fast（Stubs/bin 补
  `use JSON::Fast`，META6 声明依赖），手写 Reku::JSON 已废弃删除。
- **下一步 = Phase 5 LSP（远期）**：常驻 + 增量（诊断复用 lint/types 规则
  引擎、format-on-save 接 fmt、reveal 悬浮提示）；typecache 是增量地基。
  （原候选「fmt --staged --check 接 pre-commit」已完成——钩子现为三步：
  版本三处一致 → lint --staged → fmt --staged --check --lenient。）

## v1.1.0 已完成（2026-12-15）——增量缓存（types 温启动 1.4s）

- `Reku::TypesFork` 加文件级结果缓存：`<root>/.reku-cache.json`，条目 =
  tag + diags + reveal；tag = `nqp::sha1(内容)` | 档位 | CACHE-SCHEMA |
  Reku 版本。只缓存成功结果；损坏/schema 不符 → 当冷启动并重建。
  CLI 默认走缓存，`--no-cache` 绕过；summary 增「重算 / 缓存命中」。
- 实测 Duckula 109 文件：冷 63s → 温 1.4s；改 1 文件只重算 1。
- ⚠ 键成立的依据：CLI types 尚未接跨文件 stubs（诊断只依赖本文件 +
  档位 + 版本）。接 stubs 时必须把依赖哈希纳入 tag。
- 顺带修 no-method 的 role 误报：`Callable.can('arity')` 为 False 但
  `Callable:D` 实例（Block/Routine）实调成功 → `core-can` 见 role HOW
  返回未知放行（Duckula strict-all 新标注暴露）。
- t/08-cache（14 断言）。验收：九套 161 断言全绿；Duckula diags 2 → 1
  （仅 `IO::Path.rmtree` 已知残余）。

## v1.2.0 已完成（2026-12-15）——平台三件套

- `# reku: ignore`（`Reku::Suppress`）：行尾/独占一行抑制；`[code, …]`
  按错误码/规则名；types 与 lint 都接入；字符串里的 `#` 不算注释。
- severity：error（E-*/parse-error）> warning（W-*/unused-use/missing-type/
  bind-then-write）> info（prefer-bind）；CLI `--severity=` 过滤（默认 info）。
- `.reku.json` 配置（项目根）：severity / types.level / types.cache /
  lint.baseline / fmt.indent / fmt.width；CLI 旗标覆盖。
- 新旗标 `--indent=` / `--width=`（fmt 透传）。
- 验收：十套 190 断言全绿（t/09-policy 29 断言）。

## v1.3.0 已完成（2026-12-15）——泛型 v1

- 参数化类型解析（`RakuAST::Type::Parameterized`）：`Array[Int]` /
  `Hash[Str, Int]` / `Box[Int]` → T 带 `params`；`Array[Str].new` 推断。
- `accepts` 泛型实参：不变式（`Array[Int]` 不满足 `Array[Str]`）；
  任一侧无实参 → 放行。
- 容器元素检查（检查点 7）：`.push/.append/.unshift/.prepend` 实参、
  `$a[0] = …` 元素写入 → 比元素类型（`container-elem` 归一 `my Int @a`
  与 `Array[Int] $a` 两种写法）。
- 对拍：三例运行时真炸（EVAL 断言）。验收：十一套 212 断言全绿
  （t/10-generics 22 断言）。
- 附带修复：`Nil` 作为哨兵（`return Nil unless …` 出 `--> Int`）此前被
  E-RET 误报（raku-pm Fmt/Source.rakumod 2 条）→ accepts 对 `Nil` 放行。
- 未做（按约定）：调用点泛型实例化（`::T` 类型捕获 / `role Box[T]` 展开）
  ——成本高、语料零使用；索引读推断（`$a[0]` 返回值类型）留待需要时。
- **已发版 zef（2026-12-15）**：`raku-pm check` 0 错误 → `dist` →
  `publish --to <临时仓库>` 本地闭环 + `install Reku --version=1.3.0` 测试
  门禁 11/11 通过 → `publish --remote` 成功（`{"success": true}`）；
  `360.zef.pm` 索引可查 `Reku:ver<1.3.0>:auth<zef:skyter10086>`（15 provides）。
  `raku-pm refresh Reku` 无需；`repos update zef` 后 `info Reku` 即见 1.3.0。

## v1.4.0 已完成（2026-12-16）——Reku::Reach（Precache M6 接入）

- `lib/Reku/Reach.rakumod` + `reku reach <入口> [目录]`：静态可达集清单
  （Precache §11.1）——入口 → Use/Require 本地模块闭包；输出
  reachable_modules / unreachable_modules / confidence / unresolved /
  compile_time_effects / content_digest（schema 1）。
- 口径：动态 require（`::($n)::X` / `require $x`）→ unresolved +
  static-incomplete（消费方退化全量）；`require ::("Lit")::X` 全字面 →
  静态边（canonicalize 实测）；每文件一子进程；子进程 -I 带 Reku lib +
  项目 lib（否则被解析文件 `use X` 静态撞找不到模块 → parse-error）。
- 测试 t/11-reach 29 断言；全套 241 全绿（2026-12-16）。
- 实测坑：Raku 字符类区间是 `a..z` 不是 `a-z`（`<[A-Za-z]>` 编译报
  "Unsupported use of - as character range"）；双引号串里 `{ }` 是块插值
  （写测试夹具时 `"our sub f(--> Int) { 1 }"` 会把 `{ 1 }` 当成代码求值 →
  用 `\{ \}` 或 q:to）；`[ %(...) ]` 会把 Hash 摊成多元素（要
  `[ (%(...),) ]`）；本版 Rakudo 的 `Proc::Async.new(..., :cwd(...))`
  不生效（子进程仍跟父进程 cwd，实测）。
- **已发版 zef（2026-12-16）**：`raku-pm check Reku` 0 错误 → `dist` →
  `publish Reku --to=<temp reku-repo>` 本地闭环 + `install Reku --version=1.4.0`
  门禁通过（12 个测试文件）→ `publish Reku --remote` 成功（success true）；
  `360.zef.pm` 索引可查 `Reku:ver<1.4.0>:auth<zef:skyter10086>`（16 provides）。
- 未做：mode 分支敏感分析（v1 mode 仅回显）；reach 无持久缓存。

## 环境（Windows + MSYS bash）

- Rakudo Star 2026.11：`C:/rakudo/bin/raku.exe`（不在 PATH，全路径）
- 工作目录：`C:\Users\Administrator\Reku`
- 常用命令：
  - 跑测试：`C:/rakudo/bin/raku.exe -Ilib t/01-basic.rakutest`
  - 发布预检：`cd C:\Users\Administrator && C:/rakudo/bin/raku.exe -Iraku-pm/lib raku-pm/bin/raku-pm.raku check Reku`
  - 刷 provides：同上目录下 `… raku-pm.raku refresh Reku`
- git 身份已配（本仓库级：skyter10086 / skyter10086@aliyun.com）
- 远端：origin=gitee（主）、github=zby83 镜像

## 目录结构

```
lib/Reku.rakumod           主模块（路线图注释）
lib/Reku/SourceFiles.rakumod   文件发现
lib/Reku/Parse.rakumod         解析 + forget + 定位（unit module，our sub parse）
t/01-basic.rakutest        15 断言
docs/DESIGN.md  docs/ROADMAP.md  docs/HANDOFF.md
META6.json / README.md / Changes / .gitignore
```

## 结构惯例（与 RakuPM 同一作者手感）

- 对外入口 `unit class` + `method`（Reku::SourceFiles 同款）；
  纯函数命名空间 `unit module` + `our sub`（Reku::Parse 同款）
- 中文 commit；版本三处同步（META6 / README / Changes——README 现在
  还没有版本行，补 lint/版本纪律时对齐 raku-pm 的三处口径）
- 每条规则必有阴性对照；检测不确定不报；baseline 棘轮配静态建议
- 防假绿：子进程零输出/JSON 非法必须报出来，不静默吞

## 已知坑速查（全部实测在案，写代码前过一眼）

1. `-e` 下 `$*PROGRAM` 是 `'-e'`（子进程驱动要绑定为目标文件）
2. Raku 续行只认行尾运算符（`&&` 挂行首 → Missing block）
3. `my int/num/str` 原生类型禁止 `:=`（编译错）
4. `.=` 是 `ApplyDottyInfix + DottyInfix::CallAssign`（写检测别漏）
5. Raku 签名不支持联合类型（`Int|Str $x` → Malformed parameter；用 subset）
6. `Positional @a` 是**元素类型**约束（拒 Array/List）；sigil 即类型约束
7. `RakuAST::Macro` 本运行时不存在
8. Windows raku 父进程 `print`→stdout 被 CRT 翻 CRLF（管道捕获/spurt 干净；
   取证走 Raku 侧比较，别用 shell 重定向 diff）
9. `RakuAST::CompUnit` 没有 `.statements`（walk visit-children）
10. 测试临时目录：`LEAVE remove-tree($d) if $d ~~ IO::Path && $d.e`
    （LEAVE 早注册时变量可能还是 Any）
11. Proc::Async 缓冲用 Array 进 Pair（标量是值快照）；非零退出
    `await` 抛 X::Proc::Unsuccessful 要 try
12. 同进程重复解析同一 unit module 撞 Redeclaration → forget-packages
    （Reku::Parse 已带三修）+ 子进程隔离

## 下一步（新会话第一件事）

Phase 0–4 + v1.0.0 定型 + 门禁体系**已全部完成**（见上文各版本段）。
当前候选项：

- **L**：lint prefer-bind 降噪（存量 183 条 hint）——**已完成（棘轮
  上线）**：门禁 `--quiet` 本就静默；裸全库批量 `:=` 否决（rw 传参跨
  作用域，bind-then-write 只覆盖本文件直接赋值）；`lint-baseline.json`
  已入库（138 条去重指纹 → `lint . --baseline` 豁免全部 183、新增点名
  拦，raku-pm 862→0 同款纪律，clone 即得豁免）。日常手动全扫请带
  `--baseline`；钩子 --quiet 无需传。小瑕疵：write-baseline 模式记档后
  仍打印「发现 N 个问题」两行并存，语义可精简（未修）。
- **A**：strict-all 档收口——**已完成**：完整语义 = 只查公开（our /
  is export / 非 my method；顶层裸 sub 默认 my 不报）+ 逐项判定（任一
  参数或返回缺标注即报、消息指认参数名）+ method 覆盖（Sub/Method 是
  Routine 平行子类，此前只查 Sub 漏一半）+ line 对齐节点；baseline 豁免
  端到端验证（报→记档→豁免）。**顺带挖出 types CLI 双 G2 假绿**（slurp
  与 report 两处 try{expr;CATCH} 丢值 → 恒 0 条静默跳过）+ baseline 结构
  bug（{file=>[fp]} vs {file=>{fingerprints}}，被 G2 假绿掩盖多年），
  均已修；新增 t/07-cli-e2e（9 断言：--version + strict-all 阳性 +
  baseline 链——CLI 层首个真端到端，钉住假绿回归）。另加 `--version|-V`
  （读 META6 单一事实源）。
- **N**：no-method 检查点——**已完成**（检查点 6，DESIGN 五检查点收齐）。
  sub 调用名部分**删除**（typo 由 Raku 编译器拦 → parse 层；use 链模块
  的 sub 静态不可知——首版语料 4101 条误报实测）。方法存在性四道防线：
  ① 接收者类型推不出 → 放行；② `RakuAST::` 基类 → 放行（.can 查不到
  子类方法）；③ CORE/setting 类型 → EVAL 类型对象 + .can 权威（标识符
  白名单 + 缓存；三坑：type object .defined=False、嵌套类不在 CORE
  顶层键、`$obj // Any` 吞 type object）；④ 非 CORE 须在已知域（本文件
  class ∪ stubs 模块）→ 静态方法面（本文件 .m ∪ has 属性 accessor ∪
  stubs .m），父类链 = class-parent（Trait::Is **子节点** Type::Simple
  收集——.name/.argument 接口全空）+ 隐式 Mu 兜底（Mu.can('clone')
  实测 True）；测试文件（.t/.rakutest）已知域检查跳过（mock/role 空壳
  跨文件，语料 65 条实测）。**语料终审：308 文件 / 305 checked / crash 0
  / diags 1**（4218 → 1）——唯一残余 = `IO::Path.rmtree`（CORE 类型 +
  外部 role 混入的固有盲区，tools/ 脚本，接受为已知残余）。infer 增强：
  `.new` 返回接收者类型（operand 实测是 Type::Simple 非 Term::Name）。
- **R**：发布到 zef 生态——**已完成（2026-12-15）**：`raku-pm check Reku`
  预检 0 错误 → `dist` 打包 Reku-1.0.0.tar.gz → 本地仓库闭环（`publish
  --to` + `repos add` + `install` 测试门禁全过）→ **`publish --remote`
  真发成功**（服务端 {"success": true}），`info Reku` 生态索引已可查
  `Reku:ver<1.0.0>:auth<zef:skyter10086>`（360.zef.pm，13 模块）。
  凭据：`~/.raku-pm/credentials.json`（login --api-key 导入，host
  42.zef.pm）；发布须 `export RAKUPM_AUTHOR_AUTH=zef:skyter10086`（与
  META6 auth 一致，否则 check 警告）。后续 bump 发布同链路。
- **types CLI fork 架构 v2**（2026-12-15）：同进程循环对互 use 多文件
  仓库状态污染卡死（Duckula 18min）——新 `Reku::TypesFork`（lint 同款
  波次并行子进程架构，JSON 行协议：diags+reveal 一次回传；`--jobs` 并
  发；`REKU_LEVEL` 传档位）。cmd-types 改为消费 fork 结果（baseline 指纹
  比对留在父进程）。**Duckula 全仓 86s 跑通**（109/109 解析 0 失败），
  并挖出 6 条此前从未被检出的真漏检（ExcelRead `returns Any`+return
  Nil ×4、Plan 子类返回标注不匹配 ×2）+ 1 处 Check 崩溃（return 节点
  origin 是 type object → Nil 安全防护）。reveal 随 fork 输出。
- **P**：Phase 5 LSP（远期，建议等 RakuAST 6.e 落地再启动）

单字母指令惯例（与 raku-pm 会话同）：用户会说 A/B/C/… 或「继续」。
