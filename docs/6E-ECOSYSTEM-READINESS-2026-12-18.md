# Raku 6.e 生态就绪度扫描报告（初稿）

- 日期：2026-12-18
- 工具：Reku 1.16.x `reku migrate --target 6.e --check --json`（10 条配方：3 safe + 1 review + 6 report-only）
- 环境：Windows 11 / Rakudo Star 2026.11 / MoarVM 2026.11
- 方法：每个项目目录批量扫描；migrate 目录模式每文件独立干净子进程（避免 RakuAST/包声明同进程污染）；`--check` 仅报告不写盘。
- 范围：本机 4 个真实项目（Reku / raku-pm / Duckula / Rakuish），共 **623** 个源文件；生态 Top 100–200 发行版扫描尚未完成。

> 说明：本次扫描只做静态迁移就绪度报告，不代表对项目运行行为的完整验证；`report-only` / `review` 命中需要人工确认。

---

## 1. 总览

| 项目 | 文件数 | findings | 失败（读取/解析） | 命中配方 |
|---|---:|---:|---:|---|
| Reku | 68 | 4 | 4 | `experimental-macros`×2、`macro-removed`×2（均在测试 fixture） |
| raku-pm | 203 | 0 | 6 | — |
| Duckula | 109 | 0 | 1 | — |
| Rakuish | 243 | 2 | 3 | `io-multipath-deprecated`×2 |
| **合计** | **623** | **6** | **14** | |

- `safe` 配方（`perl-to-raku` / `perl-var-to-raku` / `perl-new-to-raku`）：**0 命中**（4 个项目的源码中未发现可自动改写的这些弃用调用）。
- `review` 配方（`io-multipath-unlink`）：**0 命中**。
- `report-only` 命中：
  - `experimental-macros` / `macro-removed`：Reku `t/16-migrate.rakutest` 中 2 组测试 fixture 字符串（故意包含 `use experimental :macros` 与 `macro m()`），属于预期内误报，不是需要迁移的业务代码。
  - `io-multipath-deprecated`：Rakuish `t/33-colors.t:93` 与 `:109` 的 `chmod 0o644, $file` / `chmod 0o755, $file`（6.e 弃用 `chmod($mode, @paths)` 旧签名；建议改为逐路径 IO 方法，如 `$file.IO.chmod(0o644)`，涉及平台测试语义需人工确认）。

## 2. 配方命中明细

| 项目 | 文件:行 | 配方 | 级别 | 初判 |
|---|---|---|---|---|
| Reku | `t/16-migrate.rakutest:144` | `experimental-macros` | report-only | 测试 fixture 字符串，非业务代码 |
| Reku | `t/16-migrate.rakutest:145` | `macro-removed` | report-only | 测试 fixture 字符串，非业务代码 |
| Reku | `t/16-migrate.rakutest:409` | `experimental-macros` | report-only | 测试 fixture 字符串，非业务代码 |
| Reku | `t/16-migrate.rakutest:410` | `macro-removed` | report-only | 测试 fixture 字符串，非业务代码 |
| Rakuish | `t/33-colors.t:93` | `io-multipath-deprecated` | report-only | 真实旧式 `chmod` 调用；6.e 下需人工迁移 |
| Rakuish | `t/33-colors.t:109` | `io-multipath-deprecated` | report-only | 真实旧式 `chmod` 调用；6.e 下需人工迁移 |

## 3. 解析失败分类（14 个文件）

这些文件未能进入配方扫描；主要是模块编译环境/依赖/自引用问题，不是配方误报：

- **Reku（4）**
  - `lib/Reku/Fix.rakumod`：`Redeclaration of symbol '&fix-rules'`（分析子进程已通过 `use Reku::Migrate` 间接加载 Reku 自身模块，再解析源文件触发符号重声明）
  - `lib/Reku/Rename.rakumod`：`A symbol '&rename-workspace' has already been exported`
  - `lib/Reku/Workspace.rakumod`：`A symbol '&workspace-index' has already been exported`
  - `lib/Reku/Fmt.rakumod`：`Type 'Reku::Fmt::Source:D' is not declared`（分析环境预编译/编译状态）
- **raku-pm（6）**
  - `lib/RakuPM/Client.rakumod`：`Invalid typename 'RakuPM::Client::SelfManager'`
  - `lib/RakuPM/HTTP.rakumod`：`Type 'RakuPM::HTTP::ConditionalResponse' is not declared`
  - `t/named-arg-check.t`、`tools/check-named-args.raku`、`tools/run-suite.raku`：`Could not find NamedArgCheck`（测试/工具依赖未装到搜索路径）
  - `t/uninstall-missing.t`：读取 `.precomp/...repo-id: Permission denied`（临时权限/锁竞争）
- **Duckula（1）**
  - `lib/Duckula.rakumod`：`A symbol '&duckula' has already been exported`（同类自引用/已加载冲突）
- **Rakuish（3）**
  - `lib/Rakuish/REPL/Session.rakumod`：`Invalid typename 'Rakuish::REPL::Session::Commands'`
  - `tools/probe/rakupp-integration.raku`、`tools/probe/rakupp-session.raku`：`An exception X::AdHoc+{X::Comp} occurred while evaluating a BEGIN`（探针脚本依赖环境）

> 改进方向：进一步隔离“分析器自身已加载的模块”与被分析源文件（如按项目 lib 以子进程隔离，避免分析进程加载待分析项目自身模块），并将测试工具依赖/权限类解析失败与真正语法错误区分展示。

## 4. 结论

1. 4 个本地真实项目对 6.e 的 **safe 自动迁移需求为 0**：没有发现 `.perl` / `$*PERL` / `Perl.new` 等可直接改写的弃用调用。
2. 唯一真实命中是 Rakuish 测试里的 2 处旧式 `chmod`（report-only），属于低风险人工迁移项。
3. report-only 的 `macro` / `experimental-macros` 命中均来自 Reku 测试 fixture，不是业务代码。
4. 解析失败率约 2.2%（14/623），集中在模块自引用/复杂类型别名/测试工具依赖；目录批量子进程隔离已消除此前的跨文件全局状态污染，但“分析器自身已加载模块”仍需进一步隔离。
5. 本次范围仅 4 个本机项目；**Top 100–200 发行版扫描、以及 `fix` 5 条规则全语料零误伤回归尚未完成**。

## 5. 后续建议

- 扩大样本到生态 Top 100–200 发行版（按发行版聚合 `reku migrate --check --json` 结果），输出完整“6.e 生态就绪度”报告。
- 将解析失败按“环境/依赖 / 自引用 / 真实语法错误”分类展示，并继续改进分析器的模块隔离。
- 给 Rakuish `t/33-colors.t` 的 `chmod` 调用提人工迁移建议（6.e 兼容）。
- 对 `reku fix` 的 safe 规则与 `migrate` 的 safe 配方跑全语料零误伤回归。
