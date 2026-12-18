# Reku 下一方向：从“静态检查”到“自动修复与迁移”

- 日期：2026-12-17
- 对象：Reku 1.6.0（本机 `C:\Users\Administrator\Reku`）
- 建议方向：**做 Raku 生态的自动修复 / 迁移 / 重构引擎，首个杀手级场景是 Raku 6.e 生态迁移**
- 一句话：`reku check` 已经能“发现问题”，下一步补上“把问题安全改掉”：`reku fix`、`reku migrate --to 6.e`、`reku rename`。

> **实施状态（2026-12-18，Reku 1.19.0）**
>
> - ✅ **已完成**：`Reku::Edit`（`t/14-edit.rakutest`）；**`reku fix` 闭环**（v1.12.0 起）：`Reku::Fix::fix-rules` 规则注册表 + `plan-fixes`（AST origin 定位诊断→TextEdit）+ `fix-file`（应用→重解析→`Reku::Lint::lint-text` 重跑 lint 无新增/目标诊断消失→幂等复检）+ CLI `reku fix`（默认 dry-run；`--write`/`--unsafe`/`--safe-only`/`--rules`/`--diff`/`--json`/`--staged`）；**v1.13.0 扩充到 5 条规则**：`bind-then-write`（safe）、`unused-use`（纯声明模块自动 safe；含 phaser/use/非字面量初始化等保持 review）、`prefer-bind`（review）、`perl-to-raku`（safe）、`perl-var-to-raku`（safe）；`Reku::Lint` 同步扩为六规则；`t/15-fix.rakutest` 354 断言；**v1.14.0 `reku migrate` 扩充 6.e 配方并支持目录批量，v1.16.0 增 review 配方（共 10 条：3 safe + 1 review + 6 report-only）**：safe `perl-to-raku`/`perl-var-to-raku`/`perl-new-to-raku`，review `io-multipath-unlink`（unlink/rmdir 多路径 → `(args).grep(*.IO.unlink/rmdir)`，需 `--unsafe`），report-only `macro-removed`/`experimental-macros`/`p5tie-removed`/`pm-extension`/`io-multipath-deprecated`（chmod/chown）/`role-submethod`，CLI 支持 `<文件|目录>` + `--check/--write/--diff/--safe-only/--unsafe/--rules/--json`，`t/16-migrate.rakutest` 200 断言、`t/23-fix-migrate.rakutest` 保持通过；**v1.15.0 `Reku::Workspace` + 跨文件导出符号重命名**：`workspace-index($root)`（`schema=reku-workspace-1`，symbols/references/imports/modules/parse_errors）、`reku rename` 跨文件导出 sub（裸名或 `Package::old`；声明 + 未限定/限定调用 + `&old`；歧义/冲突拒绝；临时工作区干净子进程重新 Parse 验证），`t/17-rename.rakutest` 101 断言、`t/24-rename.rakutest` 保持通过；`reku deps`（依赖图，v1.11.0，`t/25-deps.rakutest`）；**v1.17.0 `reku reach --profile-suggest`**：`Reku::Reach::profile-suggest` 输出 `schema=reku-profile-suggest-1`（preload 草稿、profiles_draft、heavy_modules 按体积排序、module_summary、warnings），`t/27-reach-profile-suggest.rakutest` 42 断言；供给 Precache P4 自动 profile 的前置建议能力（写回 META6/自动减重 codemod 仍未做）；**v1.17.1 `reku migrate` 修复扫描假失败**：无可应用编辑时不再二次 parse、`require Reku::Fix` 延迟加载、目录子进程 `$*PROGRAM` + 项目 lib、单文件模式对齐 `$*PROGRAM`/项目 lib、Windows `.precomp` 锁冲突重试；复扫 4 项目 624 文件解析失败 14→2（仅 Rakuish 2 个需 `RAKUPP_LIB` 的可选探针）；**v1.18.0 `reku rename` 扩展**：Workspace 新增 `type-ref`/`attribute-ref`/`named-arg` 与 package export 标记；支持 class/role（声明+限定/未限定类型引用+`does`）、method/submethod（唯一方法名声明+全工作区 `.call`）、属性（`$.x`/`$!x` 声明+内部 `$!` 引用+公开 `.x` 访问器+named-arg），以及 `rename --at=<文件:行:列> <新名>`（`t/28-rename-symbols.rakutest` 111 断言；`t/17`/`t/24` 保持通过）；**v1.19.0 P4 延迟加载 codemod + argv 分支细化**：`Reku::Reach` 区分 eager/lazy 闭包（`eager_reachable_modules`/`lazy_reachable_modules`/`lazy_requires` 含 routine），`profile-suggest` preload 用 eager 闭包；新增 `Reku::Lazy` + `reku lazy`（保守 auto：顶层 use + 模块无导出/无编译期副作用 + 仅 routine body 内限定调用 → 移入 require；其余 review；子进程 Parse 验证），`t/29-lazy-codemod.rakutest` 76 断言（含写后 stdout/stderr/exit 与直跑一致）；实测 Rakuish preload 99→eager 1/lazy 98，raku-pm 43→eager 15/lazy 28。
> - ◐ **部分完成**：`fix` 规则数 5（目标 ≥5 已达标），其中无条件 safe 3 条（`bind-then-write`/`perl-to-raku`/`perl-var-to-raku`）+ 条件 safe 1 条（`unused-use`）；`prefer-bind` 仍为 review（需 `--unsafe`）；`migrate` 配方 10 条（目标 ≥8、auto/safe ≥3 已达标；含 1 条生成补丁的 review `io-multipath-unlink`，需 `--unsafe`；其余为 safe 自动改写或 report-only）；`Workspace/Rename` 已覆盖变量、属性、子例程、class/role、method/submethod 与 `--at <path:line:col>`；**已知保守边界**：方法名需工作区唯一（未做接收者类型推导）、公开属性访问器/named-arg 按唯一名处理、未改 `use` 模块名、多声明/multi 仍拒绝；**6.e 生态就绪度初稿已完成（2026-12-18 报告，Reku 1.17.1 复扫：4 个本机项目、624 文件；safe/review 命中 0、report-only 6、解析失败 2（仅 Rakuish 可选 rakupp 探针的环境依赖），核心源码假失败 0；Top 100–200 发行版尚未扫描）**；safe 规则的语料零误伤人工复核/全量语料扫描未做；新命令输出沿用 `rakuast-json-1` schema；`rename` 无独立 `--diff` 选项（文本模式默认打印 diff）。
> - ⬜ **未开始**：`missing-type` 等无确定性改写者保持仅诊断；生态 Top 100–200 发行版扩展扫描与 `fix` 5 条规则全语料零误伤回归；GitHub Action 模板、raku-pm `migrate-check` 可选集成、JSON 契约扩展 `t/13-contracts`；迁移文章/示例。

---

## 1. 为什么选这个方向

### 1.1 你已经攒下的资产，正好差最后一层

Reku 1.6.0 已经具备：

| 已有能力 | 现状 | 在新方向里的作用 |
|---|---|---|
| `Reku::Parse` | 文本 → RakuAST，含 origin、原文切片、注释、行列号 | 提供精确的修改范围（offset/range），是所有文本编辑的地基 |
| `Reku::Types` / `Check` | 渐进类型推断、符号表、五检查点、三档严格度 | 判断符号种类/类型，支撑安全重命名与语义验证 |
| `Reku::Stubs` / `Reach` | 跨文件公开 API 签名、typecache、可达集 | 跨文件索引、重命名、迁移影响面分析 |
| `Reku::Lint` / `Fmt` | 规则检查、baseline、格式化与 DEPARSE 等值双检 | 修复对象来源；改完后的格式化/解析验证 |
| `reku` CLI JSON 契约 | lint/fmt/check/reach 均有 JSON 输出 | 修复结果可直接输出机器可消费的 edits/JSON |
| 语料回归工具 | raku-pm + Duckula 全语料回归、fork 审计 | 自动修复最怕“误伤”，已有现成的零误报验证基础设施 |

现在缺的是中间一层：**统一的文本编辑模型 + 修复规则引擎 + 跨文件工作区索引**。现有模块全部可以围绕它复用，不需要另起炉灶。

### 1.2 生态空位与时间窗口

- Raku 编辑器/LSP 已经拥挤：
  - Raku Navigator（VS Code/Emacs/Neovim）
  - Nimala::Raku-LSP（纯 Raku，LSP 3.18 + VS Code 扩展）
  - Raku++ 内置 `rakupp --lsp`
  再去正面做一个通用 LSP，投入大（常驻进程、增量解析、RakuAST 同进程撞包/重复解析问题）、竞争多，而且你自己的 ROADMAP 也把 Phase 5 LSP 放在“3+ 月量级、建议等 6.e 稳定后”。
- **自动修复 / codemod 在 Raku 生态基本空白**：没有成熟的 `reku fix` / `reku migrate` / `reku rename` 类工具；而这恰好是所有成熟语言工具链里最受用户欢迎的功能之一（对标 Ruff `--fix`、ESLint `--fix`、gofmt/`gopls rename`、jscodeshift、rustfix）。
- **6.e 时间窗口**：RakuAST 已默认，旧前端 `RAKUDO_RAKUAST=0` 将在 6.e 移除；6.e 还会移除/禁用一批旧特性（如 `macro`、P5tie 等，最终清单以官方 6.e 变更文档为准）。生态里大量存量模块需要一次“可自动化的迁移”，做“6.e 兼容扫描 + 自动迁移”的工具会直接被模块作者和发行版 CI 使用，需求真实且紧迫。
- 符合个人开发者节奏：规则一条一条加、每条独立可测、可单独发布；不用和核心团队抢时间，也不用维护常驻服务。

### 1.3 你的工具组合可以互相喂

- `reku migrate --check --json` 可以成为 **raku-pm 安装/CI 前检查**（或 GitHub Action 模板）的一部分；
- `Duckula` / `raku-pm` / `Rakuish` 继续作为全语料回归与真实语料库；
- 将来任何 LSP（包括 Nimala/Raku Navigator）要接 quick fix，只需要消费 Reku 的 edits JSON，不必重做语义分析。

---

## 2. 目标与非目标

### 2.1 目标（12 周内交付）

1. `Reku::Edit`：统一的文本编辑/补丁模型（offset + 行列、冲突检测、原样保留 BOM/CRLF/编码、diff/JSON 输出）。
2. `reku fix`：把已有诊断（lint / check / types）变成修复建议并安全应用；先支持 safe 级别，全部支持 `--dry-run`/`--diff`/`--json`。
3. `reku migrate --target 6.e`：版本化迁移配方框架 + 首批 6.e 迁移规则（可自动修的 + 只能报告给迁移建议的），可 `--check`、可 `--write`。
4. `reku rename <旧名> <新名>`：跨文件符号重命名 MVP（基于 `Reku::Parse` + `Types` + `Stubs` + `Reach` 的工作区索引）。
5. 质量门禁：每条修复规则有正反夹具、幂等测试、语料零误伤审计；发布 1.7.0 / 2.0.0。

### 2.2 非目标

- **不做通用 LSP/IDE**：只把 edits 设计成将来可直接映射到 LSP `TextEdit`/`WorkspaceEdit`，到时接别人的壳即可。
- **不做语义不确定的自动改写**：遵循 Reku 原则“宁可漏报，绝不冤枉动态惯用法”，推导不唯一的一律 `review`（只生成建议补丁，不自动落盘）。
- **不碰 Rakudo/MoarVM 核心**，不改语言语义。
- **不做会破坏用户格式的“顺手格式化”**：除非显式 `--fmt`，否则只改目标范围，保持原缩进/注释/行尾。

---

## 3. 总体架构

```text
                 ┌────────────── 已有 ──────────────┐
 源码 ──► Reku::Parse ──► RakuAST + origin/positions/comments
                 │
                 ├──► Reku::Lint / Reku::Check / Reku::Types / Reku::Stubs / Reku::Reach
                 │           │
                 │           ▼
                 │      诊断（Diag / Finding）
                 │           │
                 ▼           ▼
             ┌────── 新增 ──────┐
             │  Reku::Edit      │   TextEdit、冲突检测、应用、diff、JSON
             └──────┬───────────┘
                    │
        ┌───────────┼────────────────┐
        ▼           ▼                ▼
  Reku::Fix    Reku::Migrate   Reku::Workspace + Rename
  （诊断修复）  （版本迁移配方）  （跨文件符号索引/重命名）
        │           │                │
        └───────────┴────────────────┘
                    ▼
        验证闭环：重新 Parse → Check/Types/Lint → 幂等性 → diff 输出
```

模块依赖原则：`Edit` 不依赖任何规则；`Fix`/`Migrate`/`Rename` 都只产出 `TextEdit` 列表，由 `Edit` 统一应用。这样 CLI、JSON、未来 LSP code action 共用一套出口。

---

## 4. 模块设计

### 4.1 `Reku::Edit`（第 1–2 周）

**职责**：把“哪里改成什么”抽象成安全可应用的文本编辑。

```raku
class Reku::Edit::TextEdit {
    has Str:D  $.file        is required;
    has Int:D  $.from        is required;   # 字符偏移（Raku Str 下标）
    has Int:D  $.to          is required;
    has Str:D  $.replacement is required;
    has Str:D  $.rule        = '';
    has Str:D  $.safety      = 'safe';      # safe | review | unsafe
    has Str:D  $.message     = '';
    has Str:D  $.doc-url     = '';
}

class Reku::Edit::FileEdit {
    has Str:D $.file is required;
    has Reku::Edit::TextEdit @.edits;
}

class Reku::Edit::ApplyResult {
    has Str:D  $.path;
    has Str:D  $.before;
    has Str:D  $.after;
    has        @.applied;   # TextEdit
    has        @.skipped;   # 冲突/越界/不满足前置条件
}
```

关键规则：

- **范围来源**：优先用 `RakuAST::Origin` / 节点范围 + `Reku::Parse.text-of`；不要靠正则重扫源码定位（除非规则明确是 token 级且已验证不在字面量/注释/heredoc 中，复用 `is-literal` / `has-comment` / `is-verbatim`）。
- **冲突处理**：同一文件的 edits 按 `from` 降序应用；区间重叠时保留优先级高者并跳过冲突者，在结果里列出 `skipped`，不静默吞掉。
- **编码/行尾保真**：读取时保留原始换行风格（CRLF/LF）与 BOM；文本改动只触碰目标区间；输出前做“未改区域逐字节相等”断言（可用现有 Fmt 的保真思路）。
- **输出三种形态**：
  - 默认：直接写回（或 `--write`）；
  - `--diff`：unified diff；
  - `--json`：`{ok, files:[{path, changed, edits:[{rule,from,to,replacement,safety,message,range:{start:{line,character},end:{line,character}}}]}], skipped:[...]}`。`range` 用 0 基行列，为未来 LSP `TextEdit` 预留（注意 LSP 默认 UTF-16，如要直接喂 LSP 需在 JSON 注明编码，或后续加 `--utf16`）。
- **辅助**：`apply-edits($text, @edits)`、`detect-conflicts(@edits)`、`unified-diff($path, $before, $after)`、`edit-at-node($parse, $node, $replacement, ...)`。

测试：`t/14-edit.rakutest`，覆盖多编辑偏移降序、重叠跳过、CRLF/BOM 保真、空区间插入、全文件替换、越界拒绝、diff 格式。

### 4.2 `Reku::Fix`（第 2–4 周）

**职责**：把已有诊断变成修复动作。

```raku
role Reku::Fix::Rule {
    method id(--> Str:D) { ... }
    method safety(--> Str:D) { ... }       # safe | review
    method fixes-for(Reku::Check::Diag $diag, Reku::Parse $parse, Reku::Fix::Context $ctx --> List:D) { ... }
}
```

- 规则注册表：按诊断 code/规则名注册（`E-ASSIGN`、`unused-use`、`prefer-bind`、`missing-type`、`bind-then-write` 等）。
- **安全分级要严格**：
  - `safe`：改写后语义等价或语言规范保证的迁移，可 `--write`；
  - `review`：只生成建议补丁/diff，不加 `--unsafe` 不落盘；
  - 以下情况**必须放弃自动修复**（返回空并附原因）：命中的节点位于 heredoc/引号字符串/正则字面量/注释/verbatim Pod；存在 `EVAL`、动态符号表、`::('...')` 间接查名可能影响该符号；同一范围有多个候选规则冲突。
- 第一批规则策略：**先接 1–2 条“改写确定性最高”的现有 lint/check 规则做端到端链路验证**，其余规则先标 `review` 或仅迁移配方处理。判断标准：修复后重新解析 + types + lint 无新增诊断，且对所有语料没有一例语义变化。
- CLI：

```text
reku fix [路径] [--rules=a,b] [--safe-only] [--dry-run] [--diff] [--json] [--write] [--staged]
```

  - 默认 `--dry-run`（先看后写，防误伤）；显式 `--write` 才落盘；
  - `--json` 结构复用 `Reku::Edit` 输出；
  - 退出码：有未解决 error 诊断返回非零（沿用 check 语义），`--dry-run` 下有待改也返回可配置码，便于 CI。

**验证闭环（每次落盘前自动跑）**：

1. 对每个受影响文件应用 edits → 重新 `Reku::Parse::parse` 成功；
2. 重跑 `Reku::Check` + `Reku::Lint`（+ 若启用类型则 Types）→ 不出现新增诊断，原有被修复诊断消失；
3. 对同一文件再跑一次 fix → 0 个新 edit（幂等）；
4. 规则自带的语义断言（夹具前后对比）。

测试：`t/15-fix.rakutest`；每条规则至少 3 个正例 + 3 个反例（不应触发/应跳过） + 幂等断言。

### 4.3 `Reku::Migrate`（第 4–7 周，最具传播力）

**职责**：面向 Raku 语言版本/生态升级的“检测 + 自动迁移 + 迁移建议”。

```raku
role Reku::Migrate::Recipe {
    method id(--> Str:D) { ... }
    method target(--> Str:D) { ... }        # 如 '6.e'
    method kind(--> Str:D) { ... }          # auto | review | report-only
    method detect(Reku::Parse $parse, Reku::Migrate::Context $ctx --> List:D) { ... }
    method fix($finding --> Reku::Edit::TextEdit | Nil) { ... }
    method doc-url(--> Str) { ... }
}
```

- 配方按目标版本分组：`6.e` 为首个目标（后续可做 `6.f`、废弃 API 等）。
- 三类配方：
  - `auto`：规则确定、可自动改写（进 `fix()`）；
  - `review`：能生成补丁但需人审（如涉及导入/重命名外部符号）；
  - `report-only`：只能定位并给出迁移指引（如 slang 钩子需重定向到 RakuAST grammar，`macro` 需重写为 AST 变换/slang，`P5tie` 需改写法——具体规则以官方 6.e 变更清单为准）。
- **规则来源必须是官方/可核实清单**：Rakudo 发布说明、6.e 语言变更文档、旧前端移除说明、弃用警告。每条配方记录：来源链接、首次出现版本、示例（before/after）、边界条件、fixture。
- 首批建议覆盖方向（具体条目建立时逐条核对，不臆造）：
  1. 旧前端/旧语法移除相关的可检测写法；
  2. 已弃用方法/语法替换（例如官方给出明确替代写法的方法调用）；
  3. 6.e 下被拒绝的语法形态；
  4. 检测到 `macro` / P5tie / 旧 slang 钩子等无法机械替换的写法 → report-only + 指引。
- CLI：

```text
reku migrate --target 6.e --check  [路径] [--json]       # 只报告
reku migrate --target 6.e --write  [路径] [--diff] [--json] [--safe-only]
```

- **生态报告（传播与验证二合一）**：用 `reku migrate --target 6.e --check --json` 跑生态前 100–200 个发行版（以及 raku-pm、Duckula），生成：
  - 受影响发行版排行（report-only / auto 数量）；
  - 可自动修复比例；
  - 按配方聚合的典型代码片段。
  这份报告可以直接给模块作者开 PR、给 Rakudo 团队反馈“6.e 生态准备度”，也是工具最好的宣传素材。
- 测试：`t/16-migrate.rakutest`；每条配方有 before/after fixture；`--check` 与 `--write` 结果一致（write 后 check 清零）；幂等；全程不改非目标文件。

### 4.4 `Reku::Workspace` + `reku rename`（第 3–5 周，先做 MVP）

**职责**：跨文件符号索引 + 安全重命名。

- **索引**（`Reku::Workspace`）：
  - 输入项目根目录，复用 `Reku::SourceFiles` 收集源文件；
  - 每文件 `Reku::Parse` 后抽取：声明（包/模块、sub/method、变量、constant、enum、class/role）、引用位置、`use/require` 依赖；
  - 依赖解析复用 `Reku::Stubs` / typecache 与已安装模块；对无法解析的外部符号标 `unresolved`，不参与重命名。
- **符号键**：至少包含 `kind + 包/词法作用域路径 + 名字`；`my` 词法变量按作用域就近解析，`our`/导出符号按包解析，方法按类/role 解析。保守策略：遇到 multi 候选、role 组合、运行时 MOP 访问、导出符号被外部项目使用（不可见）等情况，默认 `review` 或直接拒绝跨文件改名。
- **rename 流程**：
  1. 在索引中定位旧符号声明与全部引用；
  2. 校验新名：符合 Raku 标识符/符号规则（保留原有 sigil/twigil/`&` 等），目标作用域无冲突；
  3. 生成 `TextEdit` 列表（只改名字 token 的区间）；
  4. 应用前 `--dry-run`/`--diff` 展示；应用后对受影响文件跑 Parse + Check/Types 验证；
  5. 输出 JSON 同 Edit 结构。
- CLI：

```text
reku rename <old-name> <new-name> [--path .] [--dry-run] [--diff] [--json] [--write]
reku rename --at path:line:col <new-name>   # 后续增强，按光标位置定位符号
```

- 先支持：文件内词法变量/例程 → 同包导出 sub → 跨文件 `use` 的导出符号 → 类/role 方法（保守）。动态特性命中即拒绝并说明原因。
- 测试：`t/17-rename.rakutest`；夹具覆盖同名遮蔽、`our` vs `my`、字符串里同名文本不得修改、注释/heredoc 不修改、冲突拒绝、dry-run 不落盘。

### 4.5 与 LSP / 编辑器 / raku-pm 的关系（第 8 周后可选）

- **LSP 映射**：`Reku::Edit` 的 JSON 增加 0 基行列 `range` 后，可直接被任何 LSP 实现映射为 `TextEdit`/`WorkspaceEdit`，用于 quick fix / rename / code action。这样将来无论是给 Nimala LSP、Raku Navigator 提扩展，还是自己做轻量 LSP，都不用重做编辑层。
- **raku-pm 集成**：可选在 `raku-pm` 增加 `raku-pm migrate-check` 或安装前提示（非阻塞），把 Reku 能力带进包管理流程。
- **GitHub Action 模板**：`reku migrate --target 6.e --check --json` + `reku check`，让模块作者一键接入 CI。
- **不做常驻 LSP 的理由**：Reku 当前每文件子进程 + 波次并行的模型适合批处理；LSP 需要增量化、低延迟、同进程解析状态管理，是另一个量级的工程。先通过文本编辑层+批处理把价值交付出来，LSP 只作为未来的薄适配层。

---

## 5. 12 周路线图

| 周 | 工作 | 交付/验收 | 状态（2026-12-18，Reku 1.12.0） |
|---|---|---|---|
| 1 | `Reku::Edit` 设计与实现 | `t/14-edit.rakutest` 全绿；offset/冲突/CRLF/BOM/diff/JSON 可用 | ✅ 已完成（`t/14`） |
| 2 | `Reku::Fix` 引擎骨架 + CLI `reku fix --dry-run/--json/--diff` | 用 1 条确定性最高的现有规则跑通“诊断 → 编辑 → 验证闭环” | ✅ 已完成（v1.12.0）：`fix-rules`/`plan-fixes`/`fix-file` + `reku fix` 子命令；`bind-then-write`（safe）跑通诊断→编辑→重解析→重跑 lint 无新增/目标消失→幂等；`t/15-fix.rakutest` 240 断言（含 CLI/`--staged`/CRLF+BOM） |
| 3–5 | `Reku::Workspace` 索引 + `reku rename` MVP（文件内 → 跨文件导出符号 → 方法） | `t/17-rename.rakutest`；在 raku-pm/Duckula 夹具上完成跨文件重命名，字符串/注释零误改；`--dry-run` 默认 | ✅ 已完成（v1.18.0）：`Reku::Workspace` 索引（symbols/references/type-ref/attribute-ref/named-arg/imports/parse_errors）；`reku rename` 覆盖变量、属性、导出 sub、class/role、method/submethod、`Package::old` 限定、`--at=<文件:行:列>`，歧义/冲突拒绝 + 临时工作区子进程重新 Parse 验证；`t/17` 101 + `t/24` 46 + `t/28` 111 断言；raku-pm/Duckula 真实样本回归可继续补 |
| 4–7 | `Reku::Migrate` 框架 + 首批 `6.e` 配方（auto/review/report-only） | `t/16-migrate.rakutest`；每条配方有文档链接与正反夹具；`--check/--write` 幂等 | ✅ 已完成（v1.16.0）：10 条配方（safe 3：`perl-to-raku`/`perl-var-to-raku`/`perl-new-to-raku`；review 1：`io-multipath-unlink`；report-only 6：`macro-removed`/`experimental-macros`/`p5tie-removed`/`pm-extension`/`io-multipath-deprecated`/`role-submethod`），每条带 `doc`/`since`/`description`；目录批量、`--check`/`--write`/`--diff`/`--safe-only`/`--unsafe`/`--rules`/`--json`；词法兜底处理 parse 失败的 macro/P5tie；`t/16` 190 断言、`t/23` 兼容 |
| 6–8 | `Reku::Fix` 扩充安全规则 + review 模式 | 规则数 ≥ 5；`--safe-only` 下语料零误伤 | ◐ 部分完成（v1.13.0）：规则数达 5 条（`bind-then-write`/`perl-to-raku`/`perl-var-to-raku` safe；`unused-use` 纯声明模块 safe、否则 review；`prefer-bind` review，经 `--unsafe` 应用），review 分级已落地；语料零误伤人工复核/全量语料扫描未做 |
| 8–10 | 生态语料回归与 6.e 兼容扫描 | 全量语料零误伤；产出“6.e 生态就绪度”报告初稿；性能可接受（单文件百毫秒级，整仓并行） | ◐ 部分完成（v1.17.1）：复扫 Reku/raku-pm/Duckula/Rakuish 624 文件并更新 `docs/6E-ECOSYSTEM-READINESS-2026-12-18.md`（safe/review 命中 0、report-only 6、解析失败 2=环境探针；v1.17.1 修复 12 个扫描假失败）；migrate 目录每文件干净子进程 + 锁竞争重试；Top 100–200 发行版扩展、`fix` 5 条规则全语料零误伤回归未做 |
| 10–11 | 集成与文档 | README/CHANGES/使用手册更新；GitHub Action 模板；`reku-pm` 可选集成方案；JSON 契约文档与 `t/13-contracts` 扩展 | ◐ 部分完成：README/Changes 随版本更新；无 GitHub Action 模板、raku-pm `migrate-check` 集成、`t/13-contracts` 新命令契约扩展 |
| 12 | 发布与传播 | 发布 1.7.0（或 2.0.0，视破坏性）；写一篇“用 reku 迁移到 6.e”的文章/演示 | ◐ 部分完成：已发布至 1.16.0（含 Edit/`reku fix` 闭环与 5 条规则/Migrate 10 条配方与目录批量/Workspace + 跨文件导出 rename/AST schema+shell+stats/deps）；无迁移文章/演示 |

**最小可演示闭环（第 2 周末就能 demo）**：`reku fix --dry-run --diff` 对一份真实模块给出可审阅补丁；第 5 周末加 `reku rename` demo；第 7 周末加 `reku migrate --target 6.e --check` 生态报告。

---

## 6. 验收指标

| 指标 | 目标 |
|---|---|
| 语料范围 | raku-pm + Duckula + 生态前 100 发行版可解析子集 |
| 误伤率 | `auto/safe` 修复后新增诊断 = 0；语料人工复核误改 = 0 |
| 幂等性 | 第二次运行 fix/migrate 产生 0 个 edit（100%） |
| 保真性 | 未修改区间逐字节不变；BOM/CRLF 保持 |
| 覆盖 | `fix` 规则 ≥ 5 条；`migrate` 6.e 配方 ≥ 8 条（其中 auto ≥ 3，其余 review/report-only）；`rename` 覆盖文件内 + 跨文件导出符号 |
| 性能 | 常见单文件 fix/rename 生成 edits < 200ms（不含子进程启动）；整仓迁移支持并行（复用现有 fork/波次机制） |
| 契约 | `--json` 新输出纳入 `t/13-contracts`；旧命令 JSON 不破坏 |
| 兼容 | 在 Rakudo 2026.11 上全绿；为 RakuAST 节点变化保留快照/回归（可加最小 API 探针，命名变体变更时快速定位） |

---

## 7. 风险与应对

| 风险 | 应对 |
|---|---|
| 自动改写改变语义（尤其 Raku 动态特性多） | 安全分级 + 保守 bail 规则 + 每条规则独立验证闭环 + 语料零误伤门禁；不确定就只出 review 建议 |
| 范围定位错（命中字符串/注释/heredoc） | 只用 AST/Origin 定位；token 级规则强制走 `is-literal/has-comment/is-verbatim` 检查 |
| 6.e 最终变更清单未冻结 | 配方框架与规则解耦；先做已明确项 + report-only；清单更新只加配方不改引擎；每条规则记录来源版本 |
| 跨文件重命名不准（导出被外部项目引用不可见） | 默认只改工作区内可见引用；对 `our`/导出符号跨项目风险显式警告或拒绝；dry-run 默认 |
| 与已有 LSP 工具重复 | 不正面竞争；把 edits 做成 LSP 兼容 JSON，给现有 LSP/编辑器当 quick-fix 后端 |
| RakuAST 持续演进影响解析 | 保留探针/语料回归；把 Parse 依赖封装在少量适配层，减少改动面 |
| 单人维护负荷 | 规则插件化、数据驱动；每个配方独立文件 + fixture；CI 自动语料回归；先做高价值少量规则 |

---

## 8. 为什么不是别的方向

| 备选 | 评估 |
|---|---|
| 通用 LSP / 编辑器服务器 | 已有 Raku Navigator、Nimala Raku LSP、rakupp --lsp；自己 ROADMAP 也把 Phase 5 放远期；实时增量解析改造成本高。先用 Edit 层把 quick-fix 能力准备好，未来可薄接任何 LSP |
| RakuAST JSON 序列化（原方案 W4） | 有价值但需求侧不确定，单独做容易“造好没人用”；可作为 `reku fix` 的顺手副产品（`reku ast --json` 导出 `Reku::Parse` 结构），等有外部消费者再独立立项更稳 |
| 编译器/运行时性能（W3/W6/W7） | 需要动核心或 MoarVM，不是生态工具开发者的主战场 |
| 继续加 linter 规则 / 类型检查规则 | 价值递减：只报错不改，用户仍要手工修；先做修复/迁移，反过来拉动诊断规则的需求与用户量 |
| 数据工具线（Duckula 等） | 是另一条独立产品线，和本方案的 Raku 生态工具主线不冲突，但当前文档问题聚焦 Raku 语言工具链，不选它作为主线 |

---

## 9. 立刻可做的三件事

1. **先写 `Reku::Edit` + `t/14-edit.rakutest`**：只做偏移编辑、冲突跳过、CRLF/BOM 保真、diff、JSON 五种能力；这是后面所有功能的地基，2–3 天可完成。
2. **用 `reku rename` 做一个真实 demo**：在 Duckula 或 raku-pm 里选一个导出 sub，把改名前后的 diff 跑出来，验证 Parse/Stubs/Reach 的跨文件定位够不够用；这一步会直接暴露索引层缺什么，比先写大量规则更有信息量。
3. **建立 6.e 配方清单表**：逐条从 Rakudo 6.e 变更文档/发布说明抄录“变更 → 可检测模式 → 可自动修/需人工 → fixture”，先出 `report-only` 也能形成生态就绪度报告，且不依赖 Rakudo 6.e 最终发布。
