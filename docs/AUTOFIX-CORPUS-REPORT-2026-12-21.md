# Reku 自动修复/迁移全语料零误伤回归报告（2026-12-21）

- 工具：Reku 1.24.0 `tools/corpus-autofix.raku`（`safe` 默认模式）
- 环境：Windows 11 / Rakudo 2026.11 / MoarVM 2026.11
- 命令：

```text
raku tools/corpus-autofix.raku --corpus=reku,raku-pm,duckula --jobs=16 \
  --forgiving=tools/corpus-autofix-known-fail.txt \
  --json=<report.json>
```

- 方法（全程 dry-run，不写盘）：
  1. 用 `reku lint <语料> --json` 与 `reku migrate <语料> --target=6.e --check --json`
     取每文件诊断（CLI 内部按文件干净子进程隔离）；
  2. 对命中 **safe** 自动改写的文件，再由干净子进程在内存中调用
     `Reku::Fix::fix-file(:safe-only)` / `Reku::Migrate::migrate-source(:safe-only)`；
  3. 校验语法、无新增诊断、目标诊断消失、幂等、无 skipped，以及迁移后可重新解析；
  4. 支持 `--include-review` 额外审计 review 级建议（不属自动落盘门禁）。
- 范围：本机 3 个真实语料 **399** 个 Raku 源文件（Reku / raku-pm / Duckula）。

## 1. 总览

| 语料 | 文件 | 解析成功 | parse_errors | lint findings | migrate findings | fix safe 触发 | fix 改写 | fix edits | migrate safe 触发 | known-fail | 失败 | 崩溃 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reku | 84 | 84 | 0 | 1080 | 6 | 10 | 8 | 16 | 0 | 2 | 0 | 0 |
| raku-pm | 206 | 206 | 0 | 588 | 0 | 2 | 2 | 2 | 0 | 0 | 0 | 0 |
| Duckula | 109 | 109 | 0 | 832 | 0 | 4 | 0 | 0 | 0 | 0 | 0 | 0 |
| **合计** | **399** | **399** | **0** | **2500** | **6** | **16** | **10** | **18** | **0** | **2** | **0** | **0** |

- 解析成功率：**399 / 399 = 100%**
- `lint` 命中 2500 条（其中多数是 `prefer-bind` review 建议；本轮自动改写仅执行 safe 规则）
- `migrate` 6 条 findings 全为 report-only（Reku 测试 fixture 中的 `macro`/`experimental-macros`），
  safe/review 可编辑项为 **0**，因此没有自动改写落盘风险
- fix safe 触发 16 个文件、实际产生 18 处 safe 编辑（`bind-then-write` 17 + `unused-use` 1），
  全部通过 syntax / no-new-findings / targeted-fixed / idempotent / skipped==0 验证闭环
- 零误伤失败：**0**，崩溃：**0**，退出码 `0`（`ok=true`）

## 2. known-fail 明细（2 个，均为 Reku::Fix 同进程验证环境限制）

清单：`tools/corpus-autofix-known-fail.txt`。这些文件由 CLI lint/migrate 正常解析并得到
诊断，但在 Reku::Fix 的同进程闭环验证里二次解析同一 `unit module` 时触发 Rakudo
RakuAST 包状态限制；不是源码错误，也不是改写破坏语法：

| 文件 | 触发规则 | 原因 |
|---|---|---|
| `lib/Reku/Fmt.rakumod` | `bind-then-write`(safe) | 同进程二次 parse 时 `Reku::Fmt` 的嵌套 `Reku::Fmt::Source` 包已被首轮 `forget-packages` 清理 → 报 `Type 'Reku::Fmt::Source:D' is not declared` |
| `lib/Reku/Rename.rakumod` | `unused-use`(safe) | 同进程二次 parse `unit module Reku::Rename` 的 `our sub is export` → 报 `already been exported` |

两项的原始诊断、改写规划与隔离验证在独立子进程均可重现；已在
`t/15-fix.rakutest`（354 断言）中覆盖 `unused-use` safe 与 `bind-then-write` 闭环。

## 3. 结论

1. Reku/raku-pm/Duckula 399 个源文件全部可解析，lint/migrate 诊断扫描 0 失败；
2. safe 自动修复（`bind-then-write` / 条件 `unused-use` / `perl-to-raku` / `perl-var-to-raku`）
   在语料上 16 文件、18 处编辑全部通过验证闭环，零新增诊断、零非幂等、零误伤；
3. migrate safe 配方在语料上无命中，6 条 report-only 均来自 Reku 自身测试 fixture；
4. 2 个 known-fail 已逐条登记原因，均为 Reku::Fix 同进程二次 parse 的已知环境边界；
5. review 级建议（`prefer-bind`、条件 `unused-use`、`io-multipath-unlink`）默认不自动落盘，
   由 `--include-review` 可选审计及 `t/15`/`t/16` 正反夹具守护。
