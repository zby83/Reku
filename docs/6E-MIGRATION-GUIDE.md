# 用 Reku 迁移到 Raku 6.e：自动修复 / 迁移 / 重命名实战指南

- 日期：2026-12-21
- 适用：Reku 1.24.0+（当前 1.25.1；`reku fix` / `reku migrate` / `reku rename` / `reku lazy`）
- 目标：把「静态诊断」变成「可审阅、可回滚、默认 dry-run 的安全改写」。

> 安全原则：**不确定就不自动改**。`safe` 可落盘；`review` 只生成建议补丁，必须
> 人工确认并显式 `--unsafe`；`report-only` 只报告不生成编辑。默认 dry-run，
> 只有显式 `--write` 才写文件。

## 1. 三十秒上手

```bash
# 1) 只看不改：列出 6.e 迁移项（0=无、1=有 findings、2=用法/IO 错误）
reku migrate . --target=6.e --check

# 2) 看将生成哪些补丁（默认只应用 safe，review 进 suggested）
reku migrate . --target=6.e --diff

# 3) 真正改写 safe 项（review 仍只提示；确认后再加 --unsafe）
reku migrate . --target=6.e --write

# 4) 自动修复 lint/types 可修项（默认 dry-run）
reku fix . --diff
reku fix . --write              # 仅 safe
reku fix . --unsafe --write     # 同时应用 review（人工确认过再执行）
reku fix . --safe-only --write  # 明确只要 safe
```

所有命令都支持 `--json` 机器可读输出（统一携带 `schema_version: 1` 与
`tool: {name: "Reku", version}`），适合 CI 与编辑器消费。

## 2. `reku migrate --target=6.e` 配方表（10 条）

| 配方 | 级别 | 说明 |
|---|---|---|
| `perl-to-raku` | safe | `.perl` → `.raku`（跳过自定义 `method perl`） |
| `perl-var-to-raku` | safe | `$*PERL` → `$*RAKU` |
| `perl-new-to-raku` | safe | `Perl.new` → `Raku.new`（跳过自定义 `Perl` 类/模块与限定名） |
| `io-multipath-unlink` | review | 多路径 `unlink/rmdir` → `(args).grep(*.IO.unlink/rmdir)`，需 `--unsafe` |
| `macro-removed` | report-only | `macro` 声明在 6.e 移除；改普通 routine 或 RakuAST 变换 |
| `experimental-macros` | report-only | `use experimental :macros` 不可用 |
| `p5tie-removed` | report-only | `use P5tie` 被禁用；改用原生容器/Proxy |
| `pm-extension` | report-only | `.pm` 扩展名不再被搜索；改 `.rakumod` / `.pm6` |
| `io-multipath-deprecated` | report-only | `chmod/chown` 旧多路径签名弃用 |
| `role-submethod` | report-only | role 内 submethod 不再组合进 class |

每条配方带 `doc`（来源链接/变更记录）、`since`、`message` 与 fixture
（`t/16-migrate.rakutest`）；每条 `--check` → `--write` → 再 `--check`
可清零，且重复 `--write` 幂等。

## 3. `reku fix` 规则表（5 条）

| 规则 | 默认级别 | 改写 |
|---|---|---|
| `bind-then-write` | safe | `my $x := ...; $x = ...` 的初始化 `:=` 改回 `=` |
| `unused-use` | 条件 safe | 未使用且目标本地模块仅纯声明 → safe 删除；否则 review |
| `prefer-bind` | review | 未重绑定的 `my $x = ...` 建议改 `:=` |
| `perl-to-raku` | safe | `.perl` 方法 → `.raku` |
| `perl-var-to-raku` | safe | `$*PERL` → `$*RAKU` |

`reku fix` 每次应用前自动跑闭环：重新 Parse → 重跑 lint 无新增/目标诊断消失
→ 幂等复检；任何一步失败都不会产生「看似成功」的结果（`verification.ok=false`）。

## 4. `reku rename` 与 `reku lazy`

```bash
# 跨文件重命名：词法变量/属性/导出 sub/class/role/method/submethod
reku rename old-name new-name .
reku rename --at=lib/Foo.rakumod:12:9 new-name .   # 按声明位置（行列 1 基）
reku rename old-name new-name . --diff             # 显式输出 diff
reku rename old-name new-name . --write --json

# 延迟加载 codemod（Precache P4）：`use Mod;` → routine 内 require
reku lazy . --check
reku lazy . --diff
reku lazy . --write --json
```

保守边界（宁可不改，不误改）：方法名需工作区唯一（未做接收者类型推导）、
公开属性访问器/named-arg 按唯一名处理、不改 `use` 模块名、multi/多声明拒绝。

## 5. 完整示例

见 `examples/6e-migration/before.rakumod` 与 `after.rakumod`：

```bash
reku migrate examples/6e-migration/before.rakumod --target=6.e --check --json
reku migrate examples/6e-migration/before.rakumod --target=6.e --diff
# safe 改写后与 after.rakumod 等价（.perl→.raku、$*PERL→$*RAKU、Perl.new→Raku.new）
```

## 6. CI 集成

### 6.1 GitHub Action 模板

复制 `templates/github-action-reku-migrate.yml` 到目标仓库的
`.github/workflows/reku-migrate.yml`：安装 Reku → 跑
`reku migrate . --target=6.e --check --json`（advisory，不阻断）→ 上传
`reku-migrate.json` 报告 → 跑 `reku check .` 静态门禁。

### 6.2 raku-pm 可选集成（`migrate-check`）

`tools/raku-pm-migrate-check.raku` 是给 raku-pm 安装前/CI 调用的包装：

```bash
raku tools/raku-pm-migrate-check.raku <发行版目录>            # 有 safe/review 项 exit 1
raku tools/raku-pm-migrate-check.raku <发行版目录> --allow-review
raku tools/raku-pm-migrate-check.raku <发行版目录> --json
```

退出码：0=可放行（仅 report-only 或无 findings），1=存在阻断项（提示
`reku migrate --write` / `--unsafe`），2=reku 调用失败。raku-pm 可把它作为
非阻塞提示或安装前门禁接入，不改变包管理器核心行为。

### 6.3 生态扫描

`tools/ecosystem-scan.raku` 按发行版目录聚合 `migrate --check --json`：

```bash
raku tools/ecosystem-scan.raku --root=reku=C:\Users\Administrator\Reku \
  --root=raku-pm=C:\Users\Administrator\raku-pm --json=scan.json
```

本机初稿结果见 `docs/6E-ECOSYSTEM-READINESS-2026-12-18.md`；Top 100–200
发行版扫描只需把克隆好的发行版目录按 `--root=name=path` 或 `--list=FILE`
传入，即可产出同样的聚合 JSON 报告。

### 6.4 全语料零误伤回归（维护者）

```bash
# 默认审计 safe 自动改写（fix safe + migrate safe），不写盘
raku tools/corpus-autofix.raku --jobs=8 --json=autofix-report.json

# 同时审计 review 级修复建议（prefer-bind / 条件 unused-use / io-multipath-unlink）
raku tools/corpus-autofix.raku --jobs=8 --include-review --json=autofix-report.json

# 可选 --corpus=reku,raku-pm,duckula,rakuish / --roots / --forgiving=FILE
```

逐文件在干净子进程里内存应用并验证语法/lint/幂等闭环，不写盘；实测报告见
`docs/AUTOFIX-CORPUS-REPORT-2026-12-21.md`。

## 7. 边界与已知限制

- `missing-type` 等没有唯一确定改写的诊断继续只报告，不自动修；
- `macro` / P5tie / slang 钩子等无法机械替换的 6.e 变更只做 report-only；
- 自动修复只处理语法/诊断闭环，不代替测试；`review` 与 `report-only` 请结合
  项目测试与代码评审；
- RakuAST/DEPARSE 的已知上游缺陷见 `docs/AST-CORPUS-REPORT-2026-12-21.md`
  的 known-fail 清单。
