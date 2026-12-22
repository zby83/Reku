# Wave 1 之后要跑的 4 条跨项目 smoke（草案，2026-12-22）

**状态：仅草案，Wave 1 未执行**（本轮只写 Reku；不跑跨项目 smoke、不改兄弟仓库）。
目的：Wave 1 的 AST/migrate 工具改动（含 K1 的子进程 `-I` 修复、K2 的 known-fail
清单缩减）落到兄弟仓库语料上做一次集成确认。执行时在 Reku 仓库根目录、git-bash 下运行，
兄弟仓库以只读方式并排检出（`../<repo>`），输出写 `out/smoke/`（不入库）。

前置：

```bash
mkdir -p out/smoke
# 兄弟仓库：../Datum ../rakuish ../RakuBench ../Prof ../Precache ../raku-pm ../duckula
# 环境：raku 在 PATH；不需要任何凭据/token
```

## S1 — raku-pm 迁移门禁（Reku → raku-pm CI 包装）

```bash
raku tools/raku-pm-migrate-check.raku ../raku-pm --allow-review --json > out/smoke/raku-pm-migrate-check.json
```

- 覆盖：`tools/raku-pm-migrate-check.raku` 调 `reku migrate <dir> --target=6.e --check --json`，
  校验 schema `reku-pm-migrate-check-1`。
- 通过标准：退出码 0；stdout 可 `from-json`；无 `safe` 自动迁移项（有则按包装约定退出 1，
  需人工决定是否另开迁移任务）；`review` 项被 `--allow-review` 接受并记录数量。

## S2 — Datum + rakuish 的 AST 严格语料回归

```bash
raku tools/corpus-ast.raku --corpus=datum,rakuish \
  --roots="datum=../Datum,rakuish=../rakuish" --jobs=12 \
  --forgiving=tools/corpus-ast-known-fail.txt --json=out/smoke/corpus-datum-rakuish.json
```

- 覆盖：两个兄弟应用的 `lib/`、`bin/`、`t/` 全部源文件；每个文件 parse + dump/query/compare
  自反 + canonical roundtrip 重解析。
- 通过标准：`totals.crashes == 0`、`totals.parse_errors == 0`（不可 forgiving 崩溃/解析失败）、
  `totals.unexpected_fail == 0`；`known_fail` 只允许命中清单（当前清单唯一项是
  `lib/RakuPM/Client/Query.rakumod`，不会命中 datum/rakuish，因此本项实质严格）。
- 记录：`totals.files / parsed / roundtrip_ok / roundtrip_failed / known_fail / unexpected_fail`。

## S3 — 性能工具链 4 仓库的 6.e 迁移聚合扫描

```bash
raku tools/ecosystem-scan.raku --root=RakuBench=../RakuBench --root=Prof=../Prof \
  --root=Precache=../Precache --root=raku-pm=../raku-pm --jobs=8 \
  --json=out/smoke/ecosystem-scan-perf.json
```

- 覆盖：`RakuBench / Prof / Precache / raku-pm` 四仓库的 `migrate --target=6.e --check` 聚合，
  schema `reku-ecosystem-scan-1`（`projects[] / totals / by_recipe / by_safety / findings`）。
- 通过标准：退出码 0；`projects[]` 四项全部 `ok=true`（无 reku 调用/JSON 解析失败）；
  记录 `totals.findings`、`by_safety.safe / review / report-only` 作为 Wave 2 基线；
  `safe > 0` 不视为 smoke 失败，但需在 Wave 2 计划中登记。
- 注意：扫描会在被扫目录的 `lib/` 下写 `.precomp`（Rakudo 预编译缓存）；兄弟仓库需可丢弃
  或提前用副本/干净检出，跑完 `git -C ../<repo> status --porcelain` 应无源码改动。

## S4 — Reku + raku-pm 自语料严格回归（K2 清单生效 + known-fail 过期检测）

```bash
raku tools/corpus-ast.raku --corpus=reku,raku-pm --jobs=12 \
  --forgiving=tools/corpus-ast-known-fail.txt --json=out/smoke/corpus-reku-rakupm.json
```

- 覆盖：Reku 自身（默认 root）+ raku-pm 全量；验证 K2 清理后 Reku 侧 **0 known-fail**，
  known-fail 只剩 raku-pm 的 `lib/RakuPM/Client/Query.rakumod`（RK-2）。
- 通过标准：`totals.parse_errors == 0`、`totals.crashes == 0`、`totals.unexpected_fail == 0`、
  `totals.roundtrip_failed == 1` 且 `totals.known_fail == 1`（若变成 0：说明 Rakudo 已修复
  RK-2 或 Reku 已规避，需删清单条目并更新 `docs/AST-KNOWN-FAIL-TRIAGE-2026-12-22.md`；
  若 >1：按 `unexpected_fail` 处理，不许加 forgiving）。
- 附：跑前 `git status --porcelain` 应干净；该命令不改兄弟仓库源码（只可能写它们的
  `lib/.precomp`，同 S3 注意）。
