# Wave 2 跨项目集成 QA 报告（K4，只读，2026-12-22）

- **执行**：Reku 集成 QA 子 Agent（K4）
- **时间**：2026-12-22 15:00–15:40（CST）
- **环境**：Windows 11 + git-bash（MSYS），Rakudo Star 2026.11 / MoarVM 2026.11
- **原则**：只写 `C:\Users\Administrator\Reku`；Datum / rakuish / RakuBench / Prof / Precache / raku-pm 全部**只读**（不改源码、不 commit、不回退）；不 push、不打 tag、不发版、不全局安装、不动 `~/.raku-pm`；所有临时产物落在 `%LOCALAPPDATA%\Temp\k4-*`（仓库外）。
- **结论**：4/4 条跨项目 smoke **PASS**，0 FAIL。发现 1 个文档/契约级别问题（Owner: raku-pm，P3）和 2 条非阻塞观察项；QA 前后 7 个仓库 `git status --porcelain` 均为空，HEAD 与版本号无变化。

---

## 1. 基线快照（跑前 / 跑后）

| 仓库 | 版本（META6） | HEAD（跑前=跑后） | 跑前 porcelain | 跑后 porcelain |
|---|---|---:|---|---|
| Datum | 0.12.0 | `0e8a975` | 空 | 空 |
| rakuish | 1.38.1 | `77473d0` | 空 | 空 |
| RakuBench | 0.4.1 | `0d25dee` | 空 | 空 |
| Prof | 0.14.0 | `b7973aa` | 空 | 空 |
| Precache | 0.23.0 | `c6860a3` | 空 | 空 |
| raku-pm | 1.18.2 | `c24528a` | 空 | 空 |
| Reku | 1.25.0 | `7d0e2c7` | 空 | 空（仅新增本报告并提交） |

> 注：各兄弟仓库 `lib/.precomp` 为既有、且被 `.gitignore` 忽略的 Rakudo 预编译缓存；本轮 `raku -Ilib` 测试可能触碰其时间戳，但无任何源码/跟踪文件改动，`git status --porcelain` 跑前跑后均为空，`git rev-parse HEAD` 未变。

---

## 2. 总览表

| # | Smoke | 关键命令 | 退出码 | 通过断言 / 结果 | 判定 |
|---|---|---|---|---|---|
| 1 | Datum ↔ Rakuish session | `raku -Ilib t/23-session-kind.t`；`raku -Ilib t/133-session-driver-contract.t`；`raku -Ilib tools/session-driver.raku {mcp,notebook,pty,backend}` | 0 / 0 / 0 | Datum 80/80；rakuish 30/30；driver 4 模式 `ok=true`，共 68 项 checks（16+35+7+10）全绿 | **PASS** |
| 2 | Precache ↔ raku-pm precomp plan | `raku -Ilib bin/raku-pm.raku precomp plan <tmp> [--from-suggest=...] --json`；`raku bin/precache-plan ... --json`；`Precache::PrecompPlan` API | 全 0 | 计划基线与 suggest 均 `ok=true`、`writes=[]`；Precache 侧 `valid=true`、`checks.*` 全 true；项目文件 sha256 前后一致 | **PASS** |
| 3 | Prof ↔ Precache worker profile | `cd Prof && raku -Ilib t/19-worker-profile.rakutest` | 0 | 145/145 顶层断言 ok（0 not ok），含真实集成子测试 45/45 | **PASS** |
| 4 | W0 bench ↔ Prof | `cd RakuBench && raku bench/run-baseline.raku --self-check` + W0-TOP5 引用核对 | 0 | 14/14 负载自检通过（cmd=7，sub=7，seed=20261222）；W0 表中 14 项 median/n 与 `baseline/w0.json` 全部一致 | **PASS** |
| 可选 S1 | Reku → raku-pm 迁移门禁 | `raku tools/raku-pm-migrate-check.raku ../raku-pm --allow-review --json` | 0 | `schema=reku-pm-migrate-check-1`、`ok=true`、`blocked=false`、212 文件、findings=0、safe/review/report_only=0 | **PASS** |
| 可选 S2 | Reku AST 严格语料（Datum+rakuish） | `raku tools/corpus-ast.raku --corpus=datum,rakuish --jobs=12 ...` | 超时 | 420s 内仅完成 Datum 25/63 文件，无 JSON 输出 | **未完成（性能观察）** |

---

## 3. 逐条详情

### 3.1 Smoke 1 — Datum ↔ Rakuish session（PASS）

依据 `rakuish/docs/DATUM-D6-SMOKE.md`。

```bash
cd /c/Users/Administrator/Datum && raku -Ilib t/23-session-kind.t
# EXIT=0；ok 行 80，not ok 0；末行：1..80
# 尾断言：ok 79 - backend transcript 记录同租约重连
#         ok 80 - backend session 后 workspace（含 runtime 目录）已清理

cd /c/Users/Administrator/rakuish && raku -Ilib t/133-session-driver-contract.t
# EXIT=0；ok 行 30，not ok 0；末行：1..30
# 尾断言：ok 29 - R2：mcp 没有在 runtime 路径上拉起/写出后端 daemon
#         ok 30 - R2：RAKUISH_BACKEND_RUNTIME 文件不存在

cd /c/Users/Administrator/rakuish
for m in mcp notebook pty backend; do raku -Ilib tools/session-driver.raku "$m"; done
```

四模式真实结果（stdout 为 JSON，stderr 为空）：

| 模式 | `ok` | checks 数 | 失败项 |
|---|---:|---:|---|
| mcp | true | 16 | 无 |
| notebook | true | 35 | 无 |
| pty | true | 7 | 无 |
| backend | true | 10 | 无 |

- 覆盖点：Datum D6 `kind=session`（80 项）、rakuish R1 驱动契约（30 项）、R4 文档所述四模式驱动（68 项检查）。
- 未发现跨仓库契约漂移；mcp 模式确认不会拉起后端 daemon（R2 回归仍成立）。

### 3.2 Smoke 2 — Precache ↔ raku-pm precomp plan（PASS）

隔离夹具（临时目录，仓库外）：`%LOCALAPPDATA%\Temp\k4-precomp-2`
- `proj/META6.json`：`K4Fixture 0.1.0`，provides 2 模块（`K4Fixture::CLI`、`K4Fixture::Core`），`raku-pm.precache = { entry: "lib/K4Fixture/CLI.rakumod", mode: "auto", isolation: "auto", preload: ["K4Fixture::CLI"] }`。
- 全部调用以 `HOME`/`USERPROFILE` 指向 `k4-precomp-2/home`、`RAKUPM_TARGET` 指向空目录 `k4-precomp-2/target`、`PRECACHE_HOME` 指向 `k4-precomp-2/pchome`，避免触碰真实 `~/.raku-pm`。

1) **raku-pm 目录计划（基线）**
```bash
cd /c/Users/Administrator/raku-pm && raku -Ilib bin/raku-pm.raku precomp plan \
  C:/Users/Administrator/AppData/Local/Temp/k4-precomp-2/proj --json
```
- EXIT=0，stderr 空。
- `ok=true`，`entry=lib/K4Fixture/CLI.rakumod`，`modules=["K4Fixture::CLI","K4Fixture::Core"]`，`preload=["K4Fixture::CLI"]`，`warnings=[]`，`writes=[]`。
- `target/` 仍为空目录；项目 4 个文件 sha256 前后一致；`raku tools/check-precomp-plan.raku plan-base.json --json` → `ok=true, errors=[]`。

2) **`--from-suggest` 消费预缓存链路**
```bash
... precomp plan <proj> --from-suggest=raku-pm/docs/fixtures/precache-suggest.sample.json --json
```
- EXIT=0；`consumed=true`，`schema=precache-suggest-1`，`draft.write_ready=true`，`applied_fields` 6 项（`provides.Fixture::Adapter`、`raku-pm.precache.{entry,mode,preload,profiles,warm}`），`profiles` 4 个（eval/script-run/version/subcommand），`writes=[]`。
- 项目文件 sha256 前后仍一致（未回写 META6）；契约校验器 `ok=true`。

3) **Precache 侧只读消费（4 种入口）**
```bash
cd /c/Users/Administrator/Precache
raku bin/precache-plan --file=<plan-base.json> --json
raku bin/precache-plan <proj> --raku-pm=C:/Users/Administrator/raku-pm/bin/raku-pm.raku --json
raku bin/precache-plan <proj> --raku-pm=... --from-suggest=<sample> --json
raku -Ilib -e 'use Precache::PrecompPlan; consume-precomp-plan(:json(...))'
```
- `--file`：EXIT=0，`schema=precache-plan-1`，`ok=true`，`valid=true`，`next_step=plan_ready`，`checks.{schema_ok,version_ok,plan_ok,fields_ok,writes_empty}=true`。
- 真实联调（Precache 拉起 raku-pm）：EXIT=0，`valid=true`，`invocation.exit_code=0 / spawned=true`，`plan.entry/preload/modules` 与 raku-pm 输出一致，`next_step=plan_ready`。
- 带 suggest 的真实联调：EXIT=0，`valid=true`，`suggestions.consumed=true`，`draft.write_ready=true`，`next_step=precache-suggest`，4 个 profiles 可见。
- 直接 API `consume-precomp-plan`：`schema=precache-plan-1, valid=true, modules=3`。
- 全程 4 次调用均无 stderr 内容；夹具 sha256 未变、`~/.raku-pm` 未被本轮写入（计划/联调均用隔离 HOME/RAKUPM_TARGET）。

### 3.3 Smoke 3 — Prof ↔ Precache worker profile（PASS）

```bash
cd /c/Users/Administrator/Prof && raku -Ilib t/19-worker-profile.rakutest
# EXIT=0；ok 145，not ok 0；日志 192 行
```
- 顶层 145 项断言全部 ok（`ok 1` … `ok 145`，含合成 heap v002 fixture、`kind=worker-profile` 回执、`prof worker-profile --json` exit 0、text 输出、HTML 输出、直接消费 worker `.sql` 等）。
- 第 145 项为真实隔离集成子测试（`# Subtest: 真实集成：隔离 PRECACHE_HOME 起 daemon → precache-profile 采集 → Prof 消费`），子测试 45/45 ok：回执 `schema=precache-worker-profile-1`、`prof worker-profile --json` exit 0、`input_kind=profile`、`profile_kind=instrumented`、HTML 含 doctype 等。
- 因测试已覆盖「真实隔离 daemon → 采集 → Prof 消费」全链路，未额外手工补采。跑后无残留 daemon 进程（仅在跑前已存在的两个 `raku` 进程）。

### 3.4 Smoke 4 — W0 bench ↔ Prof（PASS）

```bash
cd /c/Users/Administrator/RakuBench && raku bench/run-baseline.raku --self-check
# EXIT=0，耗时 6.6s
# self-check OK: 14 workloads（cmd=7, sub=7），seed=20261222
```
- 逐项通过：`jsonfast` fixture sha256+行数（1121 行）OK；compile workloads 生成器逐字节一致；7 个 cmd 负载运行 OK；7 个 sub 负载可载入且 checksum 确定（598819 / 253795 / 124419 / 14370 / 30487 / 265663 / 242253）。
- 引用的工件路径全部存在：`bench/plan.json`、`bench/baseline/w0.json`、`bench/thresholds.json`、`bench/profile-sample.raku`、`bench/tools/profile-driver.raku`、`bench/workloads/precomp/vendor/jsonfast/lib/JSON/Fast.pm6`、`bench/workloads/precomp/use-jsonfast.raku`、`bench/workloads/compile/compile-{200,500}.raku`、`bench/workloads/app/small-app.raku`、`bench/workloads/startup/tiny.raku`（当前 HEAD `0d25dee` = 0.4.1）。
- `Prof/docs/W0-TOP5-2026-12-22.md` 第 1 节权重表 14 项与 `baseline/w0.json` 的 `instances[*].timing.median_s` 及 `n` **逐项一致**（容差 5e-5，diff_count=0；如 precomp/cold 8.1824083→8.1824、startup/empty 0.6057715→0.6058、micro/oop 0.0008167→0.00082）。
- W0 文档复现命令与现状一致：`prof record --out=... --compile -- raku <file>`、`prof top <profile> [--user-only] --limit=N`、`prof report` 均存在；`bench/tools/profile-driver.raku <file> [seed] [repeat]` 签名与文档调用 `... <file> 20261222 10` 一致。
- W0 文档头部记录的分析侧基线 `Prof 0.13.1 @ 0ea03e5` 在 Prof 历史中真实存在（`git cat-file -t 0ea03e5` → commit），当前 Prof 0.14.0 `b7973aa` 是其后续提交；文档为当时快照，非失配。

### 3.5 可选：Reku 自家工具只读扫（S1/S2）

- **S1 PASS**：`raku tools/raku-pm-migrate-check.raku ../raku-pm --allow-review --json` → EXIT=0（约 148s），`schema=reku-pm-migrate-check-1`，`ok=true`，`blocked=false`，`migrate.ok=true`，`files=212`，`findings=0`，`safe=0 / review=0 / report_only=0`，stderr 空。未改动 raku-pm。
- **S2 未完成**：`raku tools/corpus-ast.raku --corpus=datum,rakuish --roots="datum=../Datum,rakuish=../rakuish" --jobs=12 --forgiving=tools/corpus-ast-known-fail.txt --json=...` 在 420s 超时被终止；日志仅到 `datum（63 文件）… 已处理 25 文件`，未生成 JSON。S3/S4 按「只读兄弟仓库」原则未跑（草案本身注明 S3/S4 会在兄弟仓库 `lib/` 写 `.precomp`）。

---

## 4. 问题单（只报告，不修对方仓库）

### K4-W2-01｜raku-pm precomp-plan 契约文档的 `plan.entry` 示例/释义与实现不一致（文档级，P3）

- **Owner**：raku-pm
- **严重度**：P3（文档/契约歧义；实现行为自洽，但会导致按文档构造 META6 或校验输出的消费方踩坑）
- **证据 1（文档）**：`raku-pm/docs/precomp-plan-contract.md:78` 将 `entry` 描述为「入口模块 / 入口声明」；`:132` 与 `:152` 的示例写 `"entry": "MyProj::CLI"`（模块名）。`docs/precomp-plan-consumer-guide.md:81` 同样只称「有效入口」，未说明必须是相对文件路径。
- **证据 2（实现）**：`raku-pm/lib/RakuPM/Precomp.rakumod:102-112` 的校验要求 `entry` 是**项目根相对的源码/可执行文件路径**，且命中 `provides` 的 value 或 `bin` 的 source；否则告警并置空：
  ```
  entry 约束：存在且在本包 provides 或 bins 范围内
  my $ok-path = $store-dir.add($entry).f;
  my $in-range = (%prov.values.first({ $_ eq $entry }).defined) || ($entry (elem) @bin-src);
  ```
- **复现**：
  ```bash
  # 夹具 META6.json 中 raku-pm.precache.entry = "K4Fixture::CLI"（模块名，按契约示例写法）
  cd /c/Users/Administrator/raku-pm && raku -Ilib bin/raku-pm.raku precomp plan \
    C:/Users/Administrator/AppData/Local/Temp/k4-precomp-2/proj --json
  # 实际输出：plan.entry = ""；warnings = ["raku-pm.precache.entry 无效（K4Fixture::CLI）：须存在且位于本包 provides 或 bin 范围内，已忽略"]；plans 仍 ok=true
  # 改为 entry = "lib/K4Fixture/CLI.rakumod" 后：plan.entry 保留，warnings=[]，ok=true
  ```
- **建议（由 raku-pm 决定）**：把契约 `entry` 字段释义与示例改为「项目根相对文件路径（如 `lib/MyProj/CLI.rakumod` 或 `bin/app`）」，或在实现中兼容模块名（映射到 `provides` 的路径）；同时给 `warnings` 场景补文档说明。
- **不影响**：本轮 `--from-suggest` 走 `draft.precache.entry` 时同样按路径校验，夹具修正为路径后全链路 PASS。

### K4-W2-02｜Reku `corpus-ast.raku` 在 Windows 上对 Datum 单仓 420s 未跑完（性能观察，P3）

- **Owner**：Reku
- **严重度**：P3（性能/可观测性；非功能错误，但影响 CI 可用性）
- **复现**：
  ```bash
  cd /c/Users/Administrator/Reku && raku tools/corpus-ast.raku --corpus=datum,rakuish \
    --roots="datum=../Datum,rakuish=../rakuish" --jobs=12 \
    --forgiving=tools/corpus-ast-known-fail.txt --json=<temp>/k4-s2-corpus.json
  ```
- **证据**：420s 超时终止，日志仅 `==> datum（63 文件）\n  ... 已处理 25 文件`，无 JSON 产物；同期 S1（raku-pm 212 文件迁移检查）耗时约 148s。未污染仓库（终止后 7 仓 porcelain 全空，无残留 raku 子进程）。
- **说明**：本次未进一步定位是单文件 driver 开销还是 `--jobs` 在 Windows 的并行退化；建议 Reku 后续在 `AST-TOOLING-ROADMAP` 中评估（如单文件超时、批处理、Windows job 模型）。S2 不计入四条 smoke 的 FAIL。
- **建议（由 Reku 决定）**：先对 Datum 单文件做 baseline 计时，确认是否个别文件卡住；给 corpus-ast 增加 `--per-file-timeout` 或进度输出。

---

## 5. 非阻塞观察项（无需修复，记录备查）

1. **W0-TOP5 采集目录约定与 RakuBench `bench/PROFILE.md` 不完全一致**（Owner: Prof / RakuBench）
   - W0-TOP5 使用 `%LOCALAPPDATA%\Temp\prof-w0` 存放 `.sql`，而 `RakuBench/bench/PROFILE.md` 推荐 `bench/out/profiles/`（out/ 不入库）。两者都避免污染仓库，仅流程不统一；W0 文中已注明临时目录，工件未入库。若要复用 W0 证据，建议后续在 Prof 文档注明或归档到约定目录。
2. **`bench/baseline/w0.json` 的 `tool.version=0.4.0`，当前 RakuBench 为 0.4.1**（Owner: RakuBench）
   - 0.4.1（`0d25dee`）只新增 `PROFILE.md` / profile 驱动 / `t/09`，未重录 baseline；14 项 median/n 与 W0 引用完全一致，属预期，不是漂移。
3. **Prof `docs/W0-TOP5-2026-12-22.md` 头部标注 `Prof 0.13.1 @0ea03e5`，当前 Prof 为 0.14.0 `b7973aa`**（Owner: Prof）
   - 该 commit 在历史中真实存在，文档是当次分析快照；`PROFILE-TOOL-ROADMAP.md` 也记录 W0 在 0.13.1 交付。阅读时注意不是当前 HEAD 的复测结果。

---

## 6. 仓库清洁度审计（只读确认）

- **跑前**（本轮任何 smoke 前）：7 仓 `git status --porcelain` 均为空；HEAD 依次为 `0e8a975 / 77473d0 / 0d25dee / b7973aa / c6860a3 / c24528a / 7d0e2c7`。
- **跑后**（所有 smoke + S1/S2 之后）：6 个兄弟仓库 `git status --porcelain` 仍为空、HEAD 未变、版本未变；未执行任何 `git commit/tag/reset/checkout` 于兄弟仓库。
- **Reku**：仅新增本文件 `docs/INTEGRATION-QA-WAVE2-2026-12-22.md` 并提交（commit 见下），提交后 `git status --porcelain` 为空。
- **临时文件**：全部位于 `C:\Users\Administrator\AppData\Local\Temp\k4-*`（smoke 日志、precomp 隔离夹具与 JSON 输出、Prof/rakuish 测试日志、S1/S2 输出），未进入任何仓库；`~/.raku-pm` 中仅见 QA 前已有的 `.raku-pm.run.lock*`（12-14 / 09:24），本轮隔离运行未新增。
- **进程**：S2 超时进程已终止；无遗留 daemon/引擎进程（`ps` 仅见跑前已存在的两个 `raku` 进程）。
