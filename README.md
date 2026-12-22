# Reku

**Raku 语言的静态工具集**——解析、检查、格式化、渐进类型检查。
渐进式路线：100% 保留原生语法，不碰语言核心，只补工具。

**当前版本：1.25.1**（以 `META6.json` 为唯一事实来源）

    raku-pm install Reku

## 相关文档

- **Raku 工具链使用手册**（跨 7 仓：Datum / Rakuish / RakuBench / Prof / Precache / raku-pm / Reku，
  含 Reku 的 check / lint / fmt / fix / types / reach / deps / ast / migrate 用法）：
  https://gitee.com/skyter10086/datum/blob/main/docs/TOOLCHAIN-MANUAL.md
- 交接与现状：`docs/HANDOFF.md`；设计定稿：`docs/DESIGN.md`；路线图：`docs/ROADMAP.md`

## 现有模块

| 模块 | 功能 | 状态 |
|---|---|---|
| `Reku::SourceFiles` | 源文件发现（lib/bin/t/tools/xt + 根散落，统一口径） | ✅ |
| `Reku::Parse` | 文本 → RakuAST（含同进程重复解析不撞包的 forget 机制、origin/字面量/注释/行列定位） | ✅ |
| `Reku::Types` | 渐进类型检查 v1：符号表 + 类型格 + 字面量推断 + `reveal`（赋值兼容检查，宁漏勿误） | ✅ v0.2.0 |
| `Reku::Check` | 检查器：Diag 错误码 + E-ASSIGN/E-RET/E-ARG 三检查点 + 三档严格度 | ✅ v0.3.0 |
| `Reku::Check::Baseline` | 基线棘轮（指纹=错误码+行内容；存量豁免只拦新增） | ✅ v0.3.0 |
| `Reku::Stubs` | 依赖模块公开 API 签名提取 + typecache（hash 未变免解析） | ✅ v0.4.0 |
| `Reku::Lint` | 六规则静态检查（unused-use / missing-type / prefer-bind / bind-then-write / perl-to-raku / perl-var-to-raku；子进程波次 + baseline + --staged） | ✅ v1.13.0 |
| `Reku::Fmt` | 格式化（七规则 + 保真双检；--check/--write/staged） | ✅ v0.5.0 |
| `Reku::Reach` | 静态可达集清单（入口 → use/require 闭包 + confidence + compile_time_effects；Precache M6 接入）；v1.19.0 区分 eager（顶层 `use`/顶层或相位 `require`）与 lazy（routine/block 内 `require`）闭包：`eager_reachable_modules` / `lazy_reachable_modules` / `lazy_requires`（含 `routine`）；`reku reach --profile-suggest` 的 preload 使用 eager 闭包并附带 lazy 边界（`schema=reku-profile-suggest-1`；绝对入口路径归一化） | ✅ v1.19.0 |
| `reku` CLI | `check/fmt/lint/fix/types/reach/files/deps/ast/migrate/rename/lazy` 总入口（bin/reku.raku；关键子命令支持 `--json` 契约；v1.20.0 起全部业务 JSON 输出统一附加 `schema_version: 1`、`tool: {name: "Reku", version}`、`ok`，`check`/`lint`/`fmt`/`files`/`types` 具名 `reku-*-1` schema；v1.22.0 `files`/`lint`/`fmt`/`types`/`check`/`fix` 支持 `--paths=a,b` 限定路径/文件集（相对项目目录，不存在/越界/非源文件报错，避免拼错路径假绿）；AST dump/query 目录批量、--stable-only/--stats/--limit/--with-span/--forgiving；migrate 目录批量每文件干净子进程 + $*PROGRAM/项目 lib/transient 锁重试；reach --profile-suggest（eager/lazy 闭包）；rename --at=<文件:行:列>；lazy 延迟加载 codemod） | ✅ v1.22.0 |
| `Reku::AST::Schema` | `rakuast-json-1` 稳定子集分级（stable/provisional/unsupported）与字段投影表 | ✅ v1.7.0 |
| `Reku::AST::Serialize` | RakuAST 结构视图序列化（JSON / JSONL / 文本树；range/span；`reku ast dump`） | ✅ v1.7.0 |
| `Reku::AST::Query` | AST 查询/定位（selector、`reku ast query/at/show`） | ✅ v1.8.0 |
| `Reku::AST::Diff` | 结构化 AST 对比（`compare --context` 附源码上下文）与 `.AST→.DEPARSE→.AST` 往返检查（`reku ast compare/roundtrip`） | ✅ v1.23.0 |
| `Reku::Edit` | 统一文本编辑模型（TextEdit / apply-edits / 冲突检测 / unified diff） | ✅ v1.8.0 |
| `Reku::AST::Render` | AST 渲染：tree / dot / mermaid / 自包含 HTML 查看器（行号、源码联动、搜索、懒渲染） | ✅ v1.23.0 |
| `Reku::AST::Errors` | 解析错误上下文诊断（`reku ast explain-error`；`--with-rakupp` 可选 Raku++ 交叉诊断） | ✅ v1.23.0 |
| `Reku::AST::Reduce` | 最小复现 reducer（内置 parse-error/deparse-fail/roundtrip-fail + `--predicate-cmd` 外部谓词） | ✅ v1.23.0 |
| `Reku::AST::Stats` | AST 节点类型/稳定性/缺失 range 统计（文件或目录批量，`reku ast stats` / `ast dump --stats`） | ✅ v1.16.0 |
| `Reku::AST::Shell` | 交互/管道 AST REPL（`reku ast shell [文件]`：`.load`/`query`/`node`/`deparse`/`tree`/`.quit`） | ✅ v1.16.0 |
| `Reku::Fix` | 修复引擎：5 条规则（`bind-then-write` safe；`unused-use` 纯声明模块 safe / 否则 review；`prefer-bind` review；`perl-to-raku` safe；`perl-var-to-raku` safe）+ 诊断→TextEdit 规划 + 重解析/重跑 lint/幂等闭环（`reku fix` 默认 dry-run，`--write` 落盘，`--unsafe` 应用 review；`--rules`/`--safe-only`/`--diff`/`--json`/`--staged`） | ✅ v1.13.0 |
| `Reku::Migrate` | 6.e 迁移配方 10 条：safe 3 条（`perl-to-raku`/`perl-var-to-raku`/`perl-new-to-raku`）+ review 1 条（`io-multipath-unlink`：unlink/rmdir 多路径 → `(args).grep(*.IO.unlink/rmdir)`，需 `--unsafe`）+ report-only 6 条（`macro-removed`/`experimental-macros`/`p5tie-removed`/`pm-extension`/`io-multipath-deprecated`/`role-submethod`）；目录批量 `reku migrate <文件\|目录> [--target=6.e] [--check\|--write] [--safe-only] [--unsafe] [--rules=a,b] [--diff] [--json]`；v1.17.1 修复扫描假失败：无编辑不再二次 parse、`require Reku::Fix` 延迟加载、子进程 `$*PROGRAM`/项目 lib/单文件项目 lib 对齐、Windows `.precomp` 锁冲突重试 | ✅ v1.17.1 |
| `Reku::Workspace` | 项目级符号/引用/import 索引（`schema=reku-workspace-1`；module/class/role/grammar/package/sub/method/submethod/variable、导出标记、call/qualified-call/变量引用/type-ref/attribute-ref/named-arg/imports、parse_errors；`workspace-index($root)`） | ✅ v1.18.0 |
| `Reku::Rename` | 保守重命名：词法变量 / 属性（`$.x`/`$!x`，含内部 `$!` 引用、公开访问器 `.x`、named-arg 与 `:x(...)`）/ 子例程（跨文件导出、限定调用、`&old`）/ class / role（声明 + 类型引用/`does`）/ method / submethod（唯一方法名，声明 + `.call`）；歧义/冲突拒绝；临时工作区子进程重新 Parse 验证；`reku rename` 默认 dry-run、`--write`、`--at=<文件:行:列> <新名>` | ✅ v1.18.0 |
| `Reku::Lazy` / `reku lazy` | P4 保守延迟加载 codemod：顶层 `use Mod;` 仅在 Mod 无导出/无编译期副作用/文件内仅 routine body 内 `Mod::call` 引用时自动改（移除 use + routine 开头 `require Mod;`，子进程 Parse 验证）；其余（导出符号/类型引用/顶层引用/BEGIN 等）只输出 review 原因；`--check/--write/--diff/--json` | ✅ v1.19.0 |
| `Reku::Reach::deps-graph` / `reku deps` | 项目级模块依赖图（`modules.deps` + `reverse_dependencies`；支持 `require ::("...")` 与编译期解析；供 Precache P3 消费） | ✅ v1.11.0 |
| `tools/corpus-regress.raku` | 全语料零误报回归（raku-pm + Duckula，types 双档 + 可选 lint，`--json` 报告） | ✅ v0.6.0 |
| `tools/corpus-ast.raku` | AST 全语料回归（Reku/raku-pm/Duckula dump+query+compare 自反+roundtrip；`--forgiving` known-fail；`--json` 报告） | ✅ v1.23.0 |
| `tools/ast-snapshot.raku` | `t/snapshots/rakuast-json/` schema 快照校验 / `--write` 更新 | ✅ v1.23.0 |
| `tools/validate-ast-schema.py` | Python `jsonschema`（Draft 2020-12）独立校验 `rakuast-json-1` 文档 | ✅ v1.23.0 |
| `tools/ast-query.py` | 非 Raku 外部消费者 demo：Python 标准库查询 `rakuast-json-1` | ✅ v1.23.0 |
| `tools/corpus-check-fork.raku` | fork 版真实语料审计（每文件一子进程，G2 假绿修复后的口径） | ✅ v1.0.0 |
| `tools/corpus-fmt-idempotent.raku` | fmt 幂等性回归（第二遍 changed=False） | ✅ v1.0.0 |
| `tools/install-hooks.raku` | 预提交钩子安装（`reku lint --staged`；`--remove` 卸载） | ✅ v0.6.0 |
| `tools/corpus-autofix.raku` | 自动修复/迁移全语料 dry-run 零误伤回归（5 条 fix 规则 + 10 条 migrate 配方内存应用/验证闭环；`--json`） | ✅ v1.24.0 |
| `tools/ecosystem-scan.raku` | 多发行版 6.e 就绪度聚合扫描（`--root=name=path`/`--list=FILE`，`schema=reku-ecosystem-scan-1`） | ✅ v1.24.0 |
| `tools/raku-pm-migrate-check.raku` | raku-pm 可选 `migrate-check` 包装（safe/review 阻断、`--allow-review`、`--json`） | ✅ v1.24.0 |
| `templates/github-action-reku-migrate.yml` | GitHub Action 模板（`reku migrate --check --json` advisory + `reku check` + 报告 artifact） | ✅ v1.24.0 |

## 路线图（对齐 mypy 的 Raku 版）

| 命令 | 功能 | 来源 |
|---|---|---|
| `reku fmt` | 格式化（七规则 + DEPARSE 等值 + 语义指纹双检） | raku-pm fmt 1.7.0–1.9.0 迁移 |
| `reku lint` | 静态检查（六规则 + baseline 棘轮） | raku-pm lint 1.3.0–1.8.0 迁移 |
| `reku types` | **渐进类型检查**：类型格 / 局部推断 / 五检查点（assign、arg-type、return-type、no-method、multi-no-match）/ 三档严格度 / 依赖 API stub 提取 / 「静态说错 ⟺ 运行时真错」对拍测试 | 新能力（本项目主菜） |
| `reku check` | 轻量总入口（lint + types 默认档） | 新 |

命名说明：`App::rak` 已是 lizmat 的 Raku 代码搜索工具，故另名 **Reku**（生态无撞名）。

## Usage

    use Reku::Parse;
    my $p = Reku::Parse::parse($source, :name($file.basename));
    $p.ast;          # RakuAST::CompUnit
    $p.text-of($n);  # 节点原文
    $p.line-of($pos); # 0 基行号

    use Reku::Types;
    Reku::Types::reveal($source);   # 类型岛 reveal 行列表（无注解 → 无警告）
    Reku::Types::infer($source).symbols;  # 本文件符号表（变量/例程/subset）

## 设计原则

- **宁可漏报，绝不冤枉动态惯用法**（误报会杀死渐进工具的信任）
- 解析不执行顶层代码（与 `raku -c` 同语义）；BEGIN 会跑
- 每文件一个子进程 + 波次并行（RakuAST 同进程重复解析会撞包声明）
- 子集静态化的基线棘轮：存量豁免、只拦新增

## 平台功能（v1.2.0）

- **抑制注释**：行尾或独占一行写 `# reku: ignore`（可选
  `[E-ASSIGN, prefer-bind]` 只抑制列出的错误码/规则名；独占一行时抑制下一行）
- **severity 分级**：`error`（E-* / parse-error）> `warning`（W-STRICT /
  unused-use / missing-type / bind-then-write）> `info`（prefer-bind）；
  CLI `--severity=error|warning|info` 设最低显示级别（默认 info）
- **配置文件** `.reku.json`（项目根；CLI 旗标覆盖）：
  `severity`、`types.level`（default/strict/strict-all）、`types.cache`、
  `types.cache_dir`、`lint.baseline`、`fmt.indent`、`fmt.width`
- **增量缓存**：`reku types` 默认按「文件哈希 + 档位 + 版本」复用上次结果
  （`--no-cache` 绕过），缓存文件 `<项目根>/.reku-cache.json`；
  v1.21.0 支持隔离目录 `--cache-dir=DIR` / `REKU_CACHE_DIR` / `types.cache_dir`
  （优先级 CLI > env > 配置），缓存文件名带项目根哈希，不写项目根，`--json` 返回 `cache_path`

## 泛型 v1（v1.3.0）

- 参数化类型解析：`Array[Int]` / `Hash[Str, Int]` / `Box[Int]`
  （`RakuAST::Type::Parameterized`）→ T 带泛型实参；`Array[Str].new` 推断
- 泛型实参兼容（不变式）：`Array[Int]` 不满足 `Array[Str]`；任一侧无实参 →
  放行（宁漏勿误）
- 容器元素检查：`.push/.append/.unshift/.prepend` 实参与 `$a[0] = …` 写入
  比元素类型（`my Int @a; @a.push("s")` → E-ARG）
