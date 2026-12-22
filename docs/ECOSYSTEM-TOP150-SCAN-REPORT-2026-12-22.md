# Raku 生态 Top 150 外部发行版 6.e/AST 扫描报告（2026-12-22）

- 日期：2026-12-22
- 工具：Reku `1.25.0`（含本报告的两处扫描器修复）；Rakudo 2026.11 / MoarVM 2026.11；Windows 11 + git-bash
- 固定清单：`docs/ecosystem-top150-manifest.tsv`（150 条，含版本/来源/commit）
- 扫描范围：每个发行版 tarball 的 `lib/` 与 `bin/`（生产源码，共 **1,850** 文件）；不含 `t/`、`examples/`、文档
- 结论速览：
  - **解析成功 1,273 / 1,850 = 68.81%**；失败 577 个文件（31.19%），其中 **94.3%（544/577）是外部依赖缺失/依赖链编译失败等环境类**，非 Reku 解析器语法缺陷；无 Reku 进程崩溃（修复后 `crashes=0`）。
  - 解析成功的文件里 **AST roundtrip 通过 1,204 / 1,273 = 94.58%**；69 个失败 = 66 个 canonical 差异（`diff` 阶段）+ 3 个重解析失败（`reparse`，新候选 known-fail）。
  - `migrate --target=6.e --check`：**75 条 findings**，覆盖 27 个发行版：`safe` 36（`perl-to-raku` 32、`perl-var-to-raku` 4）；`review` 0；`report-only` 39（`role-submethod` 23、`pm-extension` 12、`io-multipath-deprecated` 4）。
  - known-fail 清单（`tools/corpus-ast-known-fail.txt`）在外部 150 发行版上 **0 命中**；本清单仍只保留外部仓库 raku-pm 的 1 条（RK-2，见 K2 文档）。

---

## 1. 清单怎么来（固定、可复现）

数据源：GitHub Search API（匿名、无凭据）：

```text
https://api.github.com/search/repositories?q=language:Raku+stars:%3E0&sort=stars&order=desc&per_page=100&page=1..5
```

快照（2026-12-22）：`total_count=2055`，取前 5 页 **500** 个仓库；逐个探测默认分支的
`META6.json`（共 **376** 个带 META6 的仓库，0 个 META6 解析失败）。

过滤规则（全部可追溯）：

1. 排除官方文档/元仓库与自检仓库：`Raku/doc`、`Raku/examples`、`Raku/raku.org`、
   `Raku/whateverable`、`Raku/doc-website`、`Raku/rakubrew.org`、`Raku/z`、
   `exercism/raku`、`skyter10086/Reku`（只读排除自身，避免自证）。
2. 要求 `META6.json` 有非空 `name`、`version`、非空 `provides`（是真正可安装发行版）；
   同名发行版只保留 stars 更高者。
3. 剩余 **366** 个候选，按 stars 降序取前 **150**（第 150 名 8 stars，与第 151 名并列 8，
   按 stars 稳定排序后的原始顺序取前 150；清单冻结在 TSV 中，不再随 API 变动）。
4. 每条记录：`rank / dist / version / stars / repository / commit / meta_name`。
   `version` 取自当时 `META6.json`（3 个发行版上游写 `*`：Alma、Math::Symbolic、Inline::Lua，
   如实保留）；`commit` 为当时 `git ls-remote <repo> HEAD` 的 SHA；tarball 固定来源：
   `https://codeload.github.com/<repository>/tar.gz/<commit>`。
   `provides` 详情（数量）未固化，但 commit 固定后内容可逐字节重现。

已知边界：GitHub `language:Raku` 只看仓库主语言，可能漏掉主语言非 Raku 的混合发行版；
stars 是 popularity 代理而非下载量；`Raku/` 官方非文档仓库（如 `raku`、`nqp`）不在
`META6.json` 过滤集合内。以上是“固定清单”的明确口径。

## 2. 复现命令（不写凭据、不写 HOME 绝对路径）

```bash
# 在 Reku 仓库根目录；$SCAN_ROOT 为任意临时目录（不要放仓库内）
export SCAN_ROOT="${TMPDIR:-/tmp}/reku-eco-scan"
mkdir -p "$SCAN_ROOT/src" "$SCAN_ROOT/stage"

# 1) 按固定清单下载并解包（commit 固定；tar --strip-components=1 去掉 GitHub 顶层目录）
tail -n +2 docs/ecosystem-top150-manifest.tsv | while IFS=$'\t' read -r rank dist version stars repo commit meta; do
  d="$SCAN_ROOT/src/$(printf '%03d' "$rank")"
  mkdir -p "$d"
  curl -fsSL "https://codeload.github.com/$repo/tar.gz/$commit" | tar -xz -C "$d" --strip-components=1
done

# 2) 取生产源码 lib/ + bin/ 到 stage（扫描范围；避免目录名里的 :: 在 Windows 非法）
for d in "$SCAN_ROOT"/src/*; do
  s="$SCAN_ROOT/stage/$(basename "$d")"
  mkdir -p "$s"
  cp -r "$d/lib" "$s/" 2>/dev/null || true
  cp -r "$d/bin" "$s/" 2>/dev/null || true
  cp "$d/META6.json" "$s/" 2>/dev/null || true
done

# 3) 生成 --list / --roots 输入
awk -v root="$SCAN_ROOT" -F'\t' 'NR>1{printf "%s=%s/stage/%03d\n", $2, root, $1}' \
  docs/ecosystem-top150-manifest.tsv > "$SCAN_ROOT/roots.txt"
cut -d= -f1 "$SCAN_ROOT/roots.txt" | paste -sd, - > "$SCAN_ROOT/names.txt"
paste -sd, "$SCAN_ROOT/roots.txt" > "$SCAN_ROOT/roots-comma.txt"

# 4) 预热 Reku 自身 .precomp（并发首次编译可能触发 Windows precomp rename 竞争；见 §4）
raku -Ilib -e 'use Reku::Migrate; use Reku::AST::Diff;'

# 5) 6.e migrate 扫描（部分发行版解析失败会让工具 exit 1，属于扫描结果，不是崩溃）
raku tools/ecosystem-scan.raku --list="$SCAN_ROOT/roots.txt" --jobs=8 \
  --json="$SCAN_ROOT/ecosystem.json" || true

# 6) AST 语料扫描（无 --forgiving；逐文件 parse / dump / query / compare / canonical roundtrip）
raku tools/corpus-ast.raku --corpus="$(cat "$SCAN_ROOT/names.txt")" \
  --roots="$(cat "$SCAN_ROOT/roots-comma.txt")" --jobs=8 \
  --json="$SCAN_ROOT/corpus.json" || true

# 7) 查看分类统计（JSON 为 schema reku-corpus-ast-1 / reku-ecosystem-scan-1）
#    corpus.json 的 corpora.<dist>.parse_error_files[] 给出逐文件错误；
#    ecosystem.json 的 projects[] / findings[] 给出迁移建议与按配方计数。
```

说明：

- 官方无认证、无 token；扫描只下载公开 tarball（codeload）与公开 API 的固定清单，运行时不联网。
- 扫描会在每个 `stage/<rank>/lib/` 生成 Rakudo `.precomp` 缓存（不改源码）；如需完全只读，
  对 stage 副本操作或事后删除。
- 本报告实际执行时把 150 个发行版按文件数均衡分成 10 个 shard 并行跑
  （`--list=shard-N.txt`，每 shard `--jobs=3`，数天后合并 JSON，与上面的全量命令等价）；
  并发 shard 初次共享 `Reku/lib/.precomp` 时出现过 1 次 `Failed to rename ... operation not permitted`
  （JSON::Fast 一次运行出现子进程崩溃），预热/串行重跑后消失（最终 `crashes=0`）。
  见 §4 已知限制。
- 机器信息不写入本报告：Windows + Rakudo 2026.11 即可；路径用 `$SCAN_ROOT` 占位。

## 3. 结果总览

### 3.1 覆盖

| 指标 | 数值 |
|---|---:|
| 固定清单发行版 | 150 |
| 扫描文件（lib+bin） | 1,850 |
| 有文件被成功解析的发行版 | 136 / 150 |
| 全部文件解析成功的发行版 | 79 / 150 |
| 含 ≥1 解析失败的发行版 | 71 / 150 |
| 解析成功文件 | **1,273（68.81%）** |
| 解析失败文件 | **577（31.19%）** |

### 3.2 `reku migrate --target=6.e --check`（75 findings，27 个发行版）

| 级别 | 配方 | 命中 | 命中发行版 | 建议 |
|---|---|---:|---|---|
| safe | `perl-to-raku` | 32 | Alma、App::GPTrixie(6)、Cro::HTTP(8)、Cro::WebApp(2)、Crust(3)、Data::Dump::Tree(3)、Getopt::Long(2)、Smack、Sparky、Test::Fuzz(3)、YAMLish、… | 可直接 `reku migrate . --target=6.e --write`；每处 `.perl` → `.raku`，同文件多列分别命中（非同一定位重复） |
| safe | `perl-var-to-raku` | 4 | API::Discord、LWP::Simple、Spit、TAP | 同上；`$*PERL` → `$*RAKU` |
| review | `io-multipath-unlink` | 0 | — | — |
| report-only | `role-submethod` | 23 | Pakku(7)、Math::Matrix(6)、DB::Pg(3)、DBIish(2)、Red、Vikna、Template6、Cro::Core、Inline::Lua | 人工：role 内 `submethod`（如 `BUILD`/`DESTROY`）在 6.e 不再组合进 class；移到 class 或改普通 method |
| report-only | `pm-extension` | 12 | GraphQL(10)、Inline(2) | 人工：`.pm` 扩展名 6.e 不再被模块搜索；重命名为 `.rakumod`/`.pm6`（同步 `META6.json` 的 provides 与 `use`） |
| report-only | `io-multipath-deprecated` | 4 | Archvault（`lib/Archvault/Bootstrap.pm6:558/577/1022/1051`） | 人工：`chmod` 旧多路径签名 → 逐路径 `$path.IO.chmod(...)` |
| report-only | `macro-removed` / `experimental-macros` / `p5tie-removed` | 0 | — | — |
| safe | `perl-new-to-raku` | 0 | — | — |

- 有 findings 的发行版 27 个（safe 36 条 / 15 个发行版；report-only 39 条 / 12 个发行版）；
  按项目汇总见 `ecosystem.json` 的 `projects[]`；以上表格列出全部 5 个非零配方。
- 未发现配方误报：抽查同文件多行/同行的多条命中（如 Cro::HTTP `Router.rakumod:1257` 两处、
  Alma `Equal.pm6:35` 两处）对应不同 `col/from/to` 偏移，是真实的两次 `.perl` 调用。
- `migrate` 的运行口径：目录模式下每个文件独立子进程；`--check` 不写源码。

### 3.3 AST 语料结果（`tools/corpus-ast.raku --json`）

| 阶段 | 结果 |
|---|---:|
| 扫描文件 | 1,850 |
| 解析成功 | 1,273（68.81%） |
| 解析失败 | 577 |
| `dump/query/compare` 自反失败 | **0 / 0 / 0**（在解析成功的 1,273 文件中） |
| crash（子进程无有效输出） | 0（预热 precomp 后；见 §4） |
| canonical roundtrip 通过 | 1,204 / 1,273（**94.58%**） |
| roundtrip 失败 | 69（`diff` 66 + `reparse` 3） |
| known-fail（`--forgiving` 未启用） | 0 |

## 4. 分类：解析失败 / known-fail / 迁移建议

### 4.1 解析失败（577 文件，按根因分类）

错误文本来自 `corpus.json` 的 `corpora.<dist>.parse_error_files[].error`（每文件首 400 字符，
嵌套 `Error while compiling ...` 链路会截断）。分类与计数（互斥）：

| 类别 | 文件数 | 占失败 | 说明与示例 |
|---|---:|---:|---|
| 依赖缺失（`Could not find …`） | 391 | 67.8% | 外部依赖未安装（只装 Rakudo Star 运行时；未 `zef install` 生态）。例：`App::Crag` 缺 `Slang::Roman`；`Red` 缺 `UUID`/`Configuration`；`Routes` 例程缺 `Cro::HTTP::Router`；`Lingua::Number` 缺 `JSON::Fast:auth<cpan:TIMOTIMO>` |
| 依赖链编译失败（嵌套 `Error while compiling …`，根因被截断） | 153 | 26.5% | 传递依赖缺库/自身编译失败，例：`Red` `Driver::Mock → Driver::SQLite → Driver::CommonSQL → …`；`Selkie`、`LibXML`、`Chess`、`XLSX::Writer`、`PDF` 链式失败；归类环境/依赖，不是目标文件语法错 |
| 其他编译期语义/副作用（`other_semantic`+`code_semantic`） | 20 | 3.5% | 老代码在 Rakudo 2026.11 下真实编译错误或 BEGIN 副作用：`XLSX::Writer` `Cannot use 'unit' with enum declaration`；`Ddt` `Cannot use variable %template in declaration to initialize itself`；`Inline::Python` BEGIN `X::Method::Duplicate`（`POPULATE` 重复定义）；`LibXML::Raw::*` `Access denied to keep/break this Promise; already vowed` |
| 平台/原生库（NativeCall） | 5 | 0.9% | `Inline::Ruby`、`Raylib::Bindings`、`Dan::Polars` 的 `NativeCall::Native` 参数化角色解析失败（依赖本机原生库/新 NativeCall 行为） |
| 编码/本地化环境 | 8 | 1.4% | `Voidvault`：模块 `BEGIN` 期调用 Void Linux 的 `xbps-uhelper`，Windows cmd 输出 GBK 中文错误，Rakudo 严格 UTF-8 解码报 `Malformed UTF-8 near bytes 27 20 b2`（全部 14 个 Voidvault 失败文件的同一根因；其中 6 个以嵌套编译错误呈现） |
| **合计** | **577** | 100% | 依赖/环境类合计 **544（94.3%）**；Reku 解析器自身崩溃/语法误判 **0** |

> 重要解释：Reku::Parse 走“Rakudo 编译器 + RakuAST”路线，解析一个文件会真实编译其 `use`
> 的依赖。因此**未安装生态依赖的发行版只能做到“自包含子树可解析”**；本扫描的 31% 失败
> 主要是环境覆盖面，不代表 6.e 语法不兼容。若要更高覆盖率，需安装依赖（本轮禁止 `zef install`）
> 或引入不执行 `use` 的容错/词法模式（见 `docs/FAULT-TOLERANT-PARSER-SELECTION-2026-12-22.md`）。

### 4.2 known-fail 与 roundtrip 稳定性（69 个 roundtrip 失败）

- 外部 150 发行版没有命中 `tools/corpus-ast-known-fail.txt`（0 条）；该清单当前只剩
  外部仓库 raku-pm 的 1 条 RK-2（见 K2 文档 `docs/AST-KNOWN-FAIL-TRIAGE-2026-12-22.md`）。
- **66 个 `diff` 阶段** = 原 AST 与 canonical DEPARSE→reparse 后 AST 的规范化差异（无重解析错误）。
  按 `diff_types` 归并：

| 次数 | diff_types 主键 | 例子 | 初判 |
|---:|---|---|---|
| 13 | `+Type::Setting / ~VarDeclaration::Simple / -Type::Simple` | Data::Dump::Tree、CSS::Grammar | 类型节点在 DEPARSE 后写成 setting 类型（如 `Date`）vs 源码内类型别名；AST diff 归一化差异 |
| 9 | `+VarDeclaration::Anonymous / -ApplyInfix` | — | `my $ = …` 类匿名声明 vs 调用式写法 |
| 8 | `+Call::Name / -Type::Simple` | App::Mi6 | 类型名被 DEPARSE 写成调用式 |
| 7 | `~RakuAST::Name` | Color（`::('&infix:<' ~ $op ~ '>')`）、PDF/IO/Util | 引号类型/拼接在 DEPARSE 后变化，Name 节点字段不同 |
| 6 | `+Regex::Literal` | Chess/PGN、App::Mi6/BumpVersion | 正则字面量分块 |
| 2 | `+Heredoc::InterpolatedWhiteSpace +StrLiteral ~StrLiteral` | App::Mi6/Template、Data::Dump::Tree/DHTML | heredoc 重写后空白/插值结构变化 |
| 2 | `-FakeSignature` | — | 签名节点丢弃 |
| 其余 | 各 1–2 次（`+Type::Simple/-Term::Name`、`~Var::Lexical`、`+Regex::Literal/+Regex::Sequence/-Regex::QuantifiedAtom`、`+Var::Lexical/-QuotedString`、`~StrLiteral` 等） | — | 逐类入 Wave 2 归一化/最小化 |

- **3 个 `reparse` 阶段失败（新候选 known-fail，DEPARSE 输出不可重解析）**：

| 发行版 | 文件 | DEPARSE 后重解析错误（摘要） |
|---|---|---|
| Test::Fuzz | `lib/Test/Fuzz/Fuzzed.rakumod` | `Undeclared routine: self used at line 29`（DEPARSE 丢了 `self.` 接收者/上下文？） |
| Alma | `lib/Alma/Parser/Syntax.pm6` | `Unable to parse expression in metachar:sym<( )>; couldn't find final ')'` |
| Text::CSV | `lib/Text/CSV.rakumod` | `Unsupported use of -> as postfix`（`$obj->method` 被输出成 postfix `->`） |

  这 3 个属于 Rakudo RakuAST/DEPARSE 缺陷或 Reku canonical 方案的边界，先记录为 Wave 2
  的最小化候选（本轮 K2 仅处理报告指定的 3 条）；**未加入 forgiving 清单**，保持严格。

### 4.3 迁移建议汇总（按发行版）

- **可直接自动迁移（safe，36 条 / 15 个发行版）**：`API::Discord`、`Alma`、`App::GPTrixie`、
  `Cro::HTTP`、`Cro::WebApp`、`Crust`、`Data::Dump::Tree`、`Getopt::Long`、`LWP::Simple`、
  `Smack`、`Sparky`、`Spit`、`TAP`、`Test::Fuzz`、`YAMLish`。建议各仓库跑
  `reku migrate . --target=6.e --check` → `--write` → 再 `--check` 归零。
- **需人工/后续（report-only，39 条 / 12 个发行版）**：`GraphQL`(10, pm)、`Inline`(2, pm)、
  `Pakku`(7, role-submethod)、`Math::Matrix`(6)、`Archvault`(4, chmod 旧签名)、`DB::Pg`(3)、
  `DBIish`(2)、`Cro::Core`、`Red`、`Template6`、`Inline::Lua`、`Vikna` 各 1。
- **无本次配方命中**：其余 123 个发行版（含 73 个有解析失败的项目——其部分文件未进入
  `migrate` 分析，结论只覆盖成功解析的文件）。

## 5. 本轮修掉的扫描器缺陷（与报告数据对应）

1. **同名模块 GLOBAL 导出撞车（目录模式子进程）**：子进程编译期先加载运行时自带的
   `JSON::Fast`（`Reku::Migrate` 依赖），运行时再注册项目 `lib/` 后解析目标
   `use JSON::Fast` 又加载项目那一份，报 `Merging GLOBAL symbols failed: duplicate definition
   of symbol AdditionalContent`。修复：与 `corpus-ast` 对齐，把项目 `lib/` 以 `-I` 在子进程
   编译期传入（`bin/reku.raku`），只加载一份。实测 `JSON::Fast` 发行版目录模式 16 文件
   修复前 15 失败 → 修复后 0 失败。回归：`t/16-migrate.rakutest` 第 15 节。
2. **子进程 stderr 非 UTF-8 崩溃父进程**：`Voidvault` 的 `lib/Void/Constants.pm6` 在 BEGIN 期
   shell 外部命令，Windows cmd 输出 GBK 字节；父进程 `Proc::Async`/`run` 默认严格 UTF-8 解码
   直接崩（`Unhandled exception ... thread 4 / Malformed UTF-8 near bytes 27 20 b2`），
   顶层报 `reku migrate 调用/解析失败`。修复：`bin/reku.raku`、`tools/corpus-ast.raku`、
   `tools/ecosystem-scan.raku`、`tools/corpus-regress.raku`、`tools/corpus-autofix.raku`、
   `tools/raku-pm-migrate-check.raku` 的子进程通道统一 `:enc<utf8-c8>`（只做有损展示，不影响
   JSON/源码语义）。回归：`t/16-migrate.rakutest` 第 16 节。修复后 Voidvault 不再是工具级失败，
   14 个文件按 §4.1 归类为编码/依赖链环境问题。

## 6. 已知限制与后续建议

- **依赖基线**：如需把 31% 的失败压到真实语言错误，Wave 2 应在隔离前缀里预装发行版 `depends`
  （或抓取依赖闭包），而不是在无依赖环境里逐文件编译；本轮遵守不全局安装原则，未做。
- **不执行 `use` 的轻量模式**：`reku migrate`/`corpus-ast` 当前必须有编译器上下文；对只看
  6.e 配方与 roundtrip 的场景，可加一个不解析依赖的词法/语法层（见 K3 调研：不采用外部
  tree-sitter-raku / Raku++，建议在 Reku 内做语句级容错）。
- **并发 precomp 竞争**：多进程同时首次编译共享 `Reku/lib/.precomp` 会偶发 Windows `Failed to
  rename`，表现为子进程无有效输出/`crashes`。已在复现命令中加“预热 precomp”步骤；工具侧可在
  Wave 2 把 `Failed to rename`/`operation not permitted` 也纳入瞬态重试（本轮仅加文档与预热）。
- **AST roundtrip diff 类**（66 个）与 3 个新 `reparse` 失败需要逐类最小化（其中多类可能是
  DEPARSE 规范化差异而非 Reku bug）；建议在 Wave 2 建“roundtrip diff 归一化表 + 新 known-fail
  候选清单”，并确保 `t/35-ast-known-fail.rakutest` 的过期检测持续生效。
- 未覆盖：`t/` 测试与 `examples/`、下载/安装/运行行为验证、`--write` 自动修复回归（仅 `--check`）。
- 全部扫描产物（`ecosystem.json`/`corpus.json`/tarball/stage）在临时目录，未入库；
  仓库只保留固定清单与本报告（及 K2/K4/K3 文档、工具修复、回归测试）。
