# Raku 6.e 生态就绪度扫描报告（初稿）

- 日期：2026-12-18
- 工具：Reku 1.17.1 `reku migrate --target 6.e --check --json`（10 条配方：3 safe + 1 review + 6 report-only）
- 环境：Windows 11 / Rakudo Star 2026.11 / MoarVM 2026.11
- 方法：每个项目目录批量扫描；migrate 目录模式每文件独立干净子进程（避免 RakuAST/包声明同进程污染）；`--check` 仅报告不写盘。
- 范围：本机 4 个真实项目（Reku / raku-pm / Duckula / Rakuish），共 **624** 个源文件；生态 Top 100–200 发行版扫描尚未完成。

> 说明：本次扫描只做静态迁移就绪度报告，不代表对项目运行行为的完整验证；`report-only` / `review` 命中需要人工确认。

---

## 1. 总览

| 项目 | 文件数 | findings | 失败（读取/解析） | 命中配方 |
|---|---:|---:|---:|---|
| Reku | 69 | 4 | 0 | `experimental-macros`×2、`macro-removed`×2（均在测试 fixture） |
| raku-pm | 203 | 0 | 0 | — |
| Duckula | 109 | 0 | 0 | — |
| Rakuish | 243 | 2 | 2 | `io-multipath-deprecated`×2 |
| **合计** | **624** | **6** | **2** | |

- `safe` 配方（`perl-to-raku` / `perl-var-to-raku` / `perl-new-to-raku`）：**0 命中**（4 个项目的源码中未发现可自动改写的这些弃用调用）。
- `review` 配方（`io-multipath-unlink`）：**0 命中**。
- `report-only` 命中：
  - `experimental-macros` / `macro-removed`：Reku `t/16-migrate.rakutest` 中 2 组测试 fixture 字符串（故意包含 `use experimental :macros` 与 `macro m()`），属于预期内命中，不是需要迁移的业务代码。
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

## 3. 未能解析的文件（2 个）与已修复的假失败

### 3.1 剩余 2 个：编译期外部库依赖（非源码问题）

Rakuish 可选探针脚本在 `BEGIN` 阶段检查 `librakupp.so` / `RAKUPP_LIB` 环境变量：

- `tools/probe/rakupp-integration.raku`
- `tools/probe/rakupp-session.raku`

本机没有 `librakupp.so`，扫描到 `BEGIN` 时按设计抛异常；设置 `RAKUPP_LIB=/abs/path/to/librakupp.so` 后可解析。它们不属于 Rakuish 核心模块，也不影响 6.e 配方扫描。

### 3.2 Reku 1.17.1 已修复的 12 个扫描假失败

初稿扫描曾报 14 个“解析失败”；逐类定位后发现只有 2 个是真实的环境依赖，其余 12 个是扫描器隔离/二次解析问题，已在 Reku 1.17.1 修复：

1. **无编辑仍二次 parse（RakuPM::HTTP / RakuPM::Client / Rakuish::REPL::Session / Reku::Fmt 等）**
   - 根因：`migrate-source` 在 `--check` 没有可应用编辑时仍调用 `fix-source` 再次 parse；`Reku::Parse` 为清理进程状态会摘除包，而依赖模块仍在 compunit 加载缓存里，第二次 parse 便报 `Type ... is not declared` / `already been exported`。
   - 修复：无可应用编辑时直接返回等价契约字段，不再二次 parse。
2. **分析器自加载冲突（Reku::Fix）**
   - 根因：`Reku::Migrate` 顶层 `use Reku::Fix`，扫描 `lib/Reku/Fix.rakumod` 时撞 `Redeclaration of symbol '&fix-rules'`。
   - 修复：`Reku::Fix` 改为在真正需要应用编辑时延迟 `require`。
3. **`$*PROGRAM` 相对 `use lib` 找不到本地工具（raku-pm 的 NamedArgCheck 3 个文件）**
   - 根因：目录子进程没有设置 `$*PROGRAM`，`t/named-arg-check.t` / `tools/*.raku` 里的 `use lib $*PROGRAM.parent...add('tools')` 指向了错误目录。
   - 修复：目录子进程把 `$*PROGRAM` 指向被查文件；单文件模式也设置 `$*PROGRAM` 并注册项目 `lib/`。
4. **Windows `.precomp` 锁竞争（raku-pm `t/uninstall-missing.t`）**
   - 根因：8 个并行子进程同时读写同一项目 `lib/.precomp`，偶发 `repo-id: Permission denied`。
   - 修复：目录子进程对 `Permission denied` / `repo-id` / `Failed to open file` 类失败串行重试最多 2 次。

修复后复扫：raku-pm / Duckula 解析失败均为 **0**，Reku 自身为 **0**；仅剩 Rakuish 2 个外部库探针。

## 4. 结论

1. 4 个本地真实项目对 6.e 的 **safe 自动迁移需求为 0**：没有发现 `.perl` / `$*PERL` / `Perl.new` 等可直接改写的弃用调用。
2. 唯一真实命中是 Rakuish 测试里的 2 处旧式 `chmod`（report-only），属于低风险人工迁移项。
3. report-only 的 `macro` / `experimental-macros` 命中均来自 Reku 测试 fixture，不是业务代码。
4. 复扫未能解析率 **0.32%（2/624）**，且 2 个均为需要 `RAKUPP_LIB` 的可选探针；核心源码的扫描假失败已清零。
5. 本次范围仅 4 个本机项目；**Top 100–200 发行版扫描、以及 `fix` 5 条规则全语料零误伤回归尚未完成**。

## 5. 后续建议

- 扩大样本到生态 Top 100–200 发行版（按发行版聚合 `reku migrate --check --json` 结果），输出完整“6.e 生态就绪度”报告。
- 对 `BEGIN` 依赖外部库的文件，在报告中单列 `environment` 分类；或支持显式 `--skip-build-deps` 仅做词法扫描（不默认跳过）。
- 给 Rakuish `t/33-colors.t` 的 `chmod` 调用提人工迁移建议（6.e 兼容）。
- 对 `reku fix` 的 safe 规则与 `migrate` 的 safe 配方跑全语料零误伤回归。
