# Reku AST 工具方向：RakuAST 序列化、查询与调试

- 日期：2026-12-17
- 对象：Reku 1.6.0（`C:\Users\Administrator\Reku`）
- 定位：作为 **Reku 的子命令与模块族**（`Reku::AST::*` / `reku ast ...`）实现，先不单独拆 distribution
- 一句话：**把 RakuAST 变成可序列化、可查询、可对比、可调试的“X-Ray 视图”，并作为外部工具桥；这不是可执行 AST 缓存。**

> **实施状态（2026-12-21，Reku 1.23.0）—— 路线图完成**
>
> - ✅ **已完成**：`Reku::AST::Schema` / `Serialize`（`reku ast dump --format=json|jsonl|tree|dot|mermaid|html`，`--compact`/`--span`/`--out`/`--stable-only`/`--stats`；目录批量 `--format=json|jsonl|tree`）；`docs/rakuast-json-v1.schema.json`（JSON Schema 2020-12）+ `t/snapshots/rakuast-json/` 快照（`tools/ast-snapshot.raku`）与独立 Python `jsonschema` 校验（`tools/validate-ast-schema.py`，Draft 2020-12）；`Query`（`reku ast query <selector> <文件|目录>`，`--json`/`--limit`/`--with-span`）；`at` / `show`；`Diff`（`compare --context[=N]` 源码上下文、`--ignore-comments`）与 `roundtrip`（单文件/目录，`--forgiving=FILE` known-fail）；`Render`（tree/dot/mermaid/自包含 HTML：行号、节点↔源码行点击联动、类型/字段/源码搜索、按需展开懒渲染）；`Errors`（`explain-error` + `--with-rakupp` 可选 Raku++ 结构化诊断）与 `Reduce`（`--kind`/`--max-seconds`/`--out` + `--predicate-cmd` 外部谓词）；`Reku::AST::Stats`（`reku ast stats <文件|目录> [--top=N] [--json]`，`by_type`/`by_stability`/`unsupported`/`no_range`/`top`/`parse_errors`）；`Reku::AST::Shell`（`reku ast shell [文件]`：`.load`/`query`/`node`/`deparse`/`tree`/`.quit`，管道与交互）；`Reku::Reach::deps-graph` + `reku deps`（v1.11.0）。测试：`t/18`–`t/22`、`t/25`、`t/26-ast-finish.rakutest`、`t/33-ast-completion.rakutest`、`t/13-contracts.rakutest` AST 契约块。
> - ✅ **全语料回归与外部消费者**：`tools/corpus-ast.raku` 对 Reku/raku-pm/Duckula 逐文件跑 dump + query + compare 自反 + roundtrip，支持 `--forgiving` known-fail 与 JSON 报告（实测见 `docs/AST-CORPUS-REPORT-2026-12-21.md`）；`tools/ast-query.py` 作为非 Raku（Python 标准库）消费者读取 `rakuast-json-1` 查询。
> - ✅ **契约**：`t/13-contracts.rakutest` 已纳入 `ast dump/query/stats/compare/roundtrip/explain-error/reduce` 的 JSON 字段契约；新增 `t/33-ast-completion.rakutest` 覆盖 A4/A6/HTML/快照/独立 schema 校验/外部消费者/corpus 夹具。
> - ⬜ **仅在范围外未做**：可执行 AST 缓存（本路线图 §1.2 明确非目标）；Phase 5 LSP（属于 `ROADMAP.md` 远期方向，不属 AST 工具路线图）。

---

## 0. 摘要

RakuAST 已成为默认前端，但生态仍缺：

1. 稳定的结构化序列化格式（`.raku` 是构造器源码 dump，不是给外部工具消费的稳定 JSON）；
2. 便捷的 AST 查询/定位/调试界面；
3. AST 结构 diff、往返检查、错误最小化（reducer）；
4. 给编辑器/外部语言工具的统一入口。

Reku 已有最合适的底座：`Reku::Parse` 已掌握 **RakuAST + origin + 行列号 + 原文切片 + 注释识别 + 字面量/verbatim 判断 + 同进程重复解析处理**。本方向在 Reku 中补齐 `Reku::AST::*` 模块与 `reku ast` 子命令，并沿用 Reku 现有的「宁漏勿误、JSON 契约、语料零误伤、semver」纪律。

**建议的 7 个能力：**

| # | 能力 | 子命令 | 价值 |
|---|---|---|---|
| A1 | 版本化 JSON schema（`rakuast-json` v1） | `reku ast dump` | 外部工具可消费的结构化 AST；稳定子集 |
| A2 | AST 查询 | `reku ast query` | 按节点类型/字段/范围查询，替代临时脚本 |
| A3 | 位置定位与节点检查 | `reku ast at` / `show` / `shell` | 调试“这行代码到底解析成了什么” |
| A4 | 结构 diff | `reku ast compare` | 忽略注释/空白的语义级 diff；验证重构、格式化、DEPARSE |
| A5 | 往返检查 | `reku ast roundtrip` | `.AST → .DEPARSE → .AST` 结构一致性回归 |
| A6 | 错误解释 + 自动 reducer | `reku ast explain-error` / `reduce` | 无容错解析下的诊断辅助；给 Rakudo 提 issue 的最小复现 |
| A7 | 可视化 | `reku ast dump --format=html|tree|dot|mermaid` | 自包含交互式 AST 查看器；离线可用 |

**明确不做**：可执行 AST 序列化/反序列化缓存（见 §1.2）、全量容错解析、承诺所有 RakuAST 节点字段稳定、重写格式化器。

---

## 1. 现状、边界与关键判断

### 1.1 生态现状

- Rakudo：`Str.AST` 得到 RakuAST；`.raku`/gist 输出构造器形式；`.DEPARSE` 还原源码。官方文档仍写明 RakuAST 文档在持续补充、开发仍在进行（experimental 状态未完全解除）。
- Rakudo 没有公开的 AST JSON schema；也没有语法容错恢复（输入 `sub foo( {` 直接 `Missing block` 中止）。
- Raku++ 有 `--rakuast[=tree,attrs,compunit]` 视图与自己的 `--ast-roundtrip`；可作为对照 oracle，但不等于 Rakudo 运行时 RakuAST 对象。
- 社区有 ASTQuery 等探索；编辑器 LSP 有 Raku Navigator / Nimala::Raku-LSP，但各自实现自己的分析/符号层。
- Reku 已有 `Reku::Parse`（origin/line/col/text-of/comments）、`Types`、`Check`、`Lint`、`Fmt`、`Reach` 与 CLI JSON 契约（`t/13-contracts.rakutest`）。

### 1.2 先分清两种“序列化”

| 目标 | 可行性 | 说明 |
|---|---|---|
| **结构视图序列化**：AST → 稳定 JSON/树，供查询、调试、可视化、外部工具消费 | ✅ 可行且高价值 | 有损（不保证还原执行语义/闭包/运行时对象），但足够工具链使用；本方案主打 |
| **可执行 AST 缓存**：序列化后反序列化回可执行 RakuAST/字节码 | ❌ 不在本工具承诺 | Raku 社区观点：RakuAST 最可靠的“序列化格式”就是 Raku 源码本身；闭包、运行时对象、BEGIN 副作用、MOP、源位置使通用往返极难。预编译缓存是 Rakudo precomp 的职责 |

因此术语上对用户统一为 **“AST 结构视图 / AST JSON”**，避免让人误以为是可执行缓存。

### 1.3 原则

1. **Reku 纪律**：宁可漏报/不支持，不假装完备；不确定的节点字段标 `unsupported`/`experimental`，不编造。
2. **稳定子集 + 版本化**：schema 版本独立于 Reku 版本；稳定子集节点保证字段语义，其余只给 type/range/children。
3. **不改变解析行为**：默认路径不改 Rakudo、不改源码、不执行用户程序；所有解析复用 `Reku::Parse::parse`（BEGIN 语义与 `raku -c` 一致）。
4. **同一 JSON 出口**：CLI 文本给人看，`--json` 给机器；输出纳入 `t/13-contracts` 风格契约测试。
5. **可回归**：schema 快照 + 语料往返 + 每个子命令正反夹具。

---

## 2. 目标与非目标

### 2.1 12 周目标

1. 发布 `rakuast-json` v1 schema（JSON Schema 文件 + 文档 + 示例）；
2. `reku ast dump|query|at|show|compare|roundtrip` 可用且 JSON 稳定；
3. `reku ast explain-error` 与 `reduce`（最小复现）MVP；
4. 自包含 HTML 可视化查看器（由 AST JSON 生成）；
5. 全量语料回归：Reku 自库 + raku-pm + Duckula 解析文件可 dump/query/roundtrip，无误伤；
6. 至少 1 个外部消费者（如 Python/Rust 小工具）读取 `rakuast-json` 并完成查询，证明“外部工具桥”成立。

### 2.2 非目标

- 不做可执行 AST 缓存/替代 precomp；
- 不做完整容错解析或 Prism 式错误恢复（最多在 `explain-error` 做只读诊断辅助）；
- 不承诺 RakuAST 全量节点字段稳定；
- 不做 LSP/IDE 服务器（只输出 JSON 供其消费）；
- 不重写 `Reku::Fmt` 或 Raku 格式化器；
- 不依赖 Raku++/外部命令作为运行必需（对照仅可选）。

---

## 3. 模块架构

```text
Reku::Parse（已有：RakuAST + origin + line/col + comments + text-of）
        │
        ├── Reku::AST::Schema      稳定子集定义、节点字段投影表、版本号
        ├── Reku::AST::Serialize   RakuAST/Parse -> 扁平节点 JSON / JSONL / CBOR(可选)
        ├── Reku::AST::Query       selector 解析与求值
        ├── Reku::AST::Inspect     at 位置定位、节点祖先链、shell
        ├── Reku::AST::Diff        规范化结构 diff（忽略注释/空白）
        ├── Reku::AST::Reduce      最小复现 reducer（行/词法/delta-debug）
        ├── Reku::AST::Render      tree / dot / mermaid / 自包含 HTML
        └── Reku::AST::Errors      explain-error 诊断上下文
        │
        └── bin/reku.raku 增加 `ast` 子命令
```

建议新增文件（按现有 `lib/Reku/...` 约定）：

```text
lib/Reku/AST.rakumod
lib/Reku/AST/Schema.rakumod
lib/Reku/AST/Serialize.rakumod
lib/Reku/AST/Query.rakumod
lib/Reku/AST/Inspect.rakumod
lib/Reku/AST/Diff.rakumod
lib/Reku/AST/Reduce.rakumod
lib/Reku/AST/Render.rakumod
lib/Reku/AST/Errors.rakumod
docs/rakuast-json-v1.schema.json
t/18-ast-schema.rakutest
t/19-ast-cli.rakutest
t/20-ast-diff-roundtrip.rakutest
```

依赖：仅 `JSON::Fast`（已有）；不新增重依赖；`sqlite`/`libxml` 等不需要。

---

## 4. `rakuast-json` v1 Schema 草案

### 4.1 结构

```json
{
  "schema": "rakuast-json-1",
  "compiler": { "name": "rakudo", "version": "2026.11", "language_level": "6.d" },
  "source": { "path": "lib/Foo.rakumod", "chars": 1234, "sha1": "..." },
  "root": 0,
  "nodes": [
    {
      "id": 0,
      "type": "RakuAST::CompUnit",
      "parent": null,
      "children": [1],
      "range": { "start": [0, 0], "end": [42, 1] },
      "fields": {}
    },
    {
      "id": 1,
      "type": "RakuAST::StatementList",
      "parent": 0,
      "children": [2],
      "range": { "start": [0, 0], "end": [42, 1] },
      "fields": {}
    }
  ]
}
```

### 4.2 规则

- **扁平节点数组 + 数字 id + parent/children**：避免深层嵌套，方便 Python/Rust/JS 处理；
- **range**：`[line, col]` 统一 0 基（与 Reku::Parse 的 `line-of/column-of` 对齐），并保留可选 `from`/`to` 字符偏移；文档明确编码（Raku Str 下标/字符列），如需 LSP UTF-16 另给转换工具，不在 v1 混用；
- **span 缺失**：RakuAST 节点若无法取得独立范围，取 `range: null` 并在文档说明；绝不猜测错范围；
- **稳定子集分级**（与之前规划一致）：
  - S（稳定字段）：`CompUnit`、`StatementList`、`Statement::Expression`、常用 `Statement::*`、`Block`、`Call`、`ApplyInfix`/`ApplyPrefix`/`ApplyPostfix`、`Name`、变量声明/引用核心节点、基础字面量 `IntLiteral`/`StrLiteral`/`NumLiteral`/`BoolLiteral`、`Signature`/`Parameter`、`QuotedString` 等；
  - P（临时）：字段可增删，标 `"stability": "provisional"`；
  - I（内部/未知）：只输出 `id/type/parent/children/range` + `"unsupported": true`，不输出 fields；
- **确定性**：节点 id 按遍历顺序（先序遍历）稳定分配；JSON 序列化时字段顺序固定（便于快照/对比）；
- **文本片段**：默认不输出节点原文（控制体积）；`--span` 可附带 `span_text`（受上限保护，超长截断）；
- **大文件**：`--format=jsonl` 每行一个节点，或 `--format=json --compact`；另加 `reku ast dump --stats` 输出节点数/深度；
- **schema 文件**：`docs/rakuast-json-v1.schema.json`（JSON Schema draft 2020-12），CI 用示例/语料输出校验；
- **版本策略**：同 major 内只增可选字段；删除/改语义必须 `rakuast-json-2`；Schema 文档列出每个版本的变更（参考 CPython AST changelog 做法）。

---

## 5. CLI 契约

所有子命令支持 `--json`；文本输出默认给人看；退出码遵循现有 Reku 约定（0 成功；非零按错误类别，如 1 有差异/发现，2 用法/IO 错误）。输出 JSON 必须纳入 `t/13-contracts.rakutest` 风格测试。

### 5.1 `reku ast dump`

```text
reku ast dump <file|dir> [--format=json|jsonl|tree|dot|mermaid|html]
              [--out=<path>] [--compact] [--span] [--stable-only] [--stats] [--json]
```

- `json`：`rakuast-json` v1；
- `tree`：缩进文本树（节点类型 + 范围 + 关键字段摘要）；
- `dot`/`mermaid`：图（适合小片段/教学）；
- `html`：自包含交互式查看器（见 §6.6）；
- `--stats`：节点类型直方图、深度、解析失败文件列表。

### 5.2 `reku ast query`

```text
reku ast query <selector> <file|dir> [--json] [--limit=N] [--with-span]
```

v1 selector 建议保持小而清晰（可参考 ASTQuery 习惯但先做核心）：

```text
Call                          # 节点类型（RakuAST::Call 可省略前缀）
Call[name=say]                # 类型 + 字段相等（字段名按 Schema 映射）
Call > .int                   # 子节点选择（直接子级）
VarDeclaration ..Literal      # 后代选择
*[range.start.line >= 10]     # 位置过滤（可选 v1.1）
```

输出每条命中：`{id,type,range,path:"0.1.2",fields_excerpt,file}`；`--json` 给数组 + 计数。

### 5.3 `reku ast at` / `show` / `shell`

```text
reku ast at <file:line:col> [--json]
reku ast show <file> <id|path> [--json]
reku ast shell [file]     # 交互：解析片段 / 检查节点 / DEPARSE / 查询
```

- `at`：找最内层包含该位置的节点，打印祖先链（每级 `type range`）、节点原文、DEPARSE 结果；
- `show`：输出节点字段、range、子节点、`.raku` 摘要、对应源码；
- `shell`：REPL 式，支持 `.load file`、`query ...`、`node <id>`、`deparse <id>`、`tree <id>`；不执行用户程序（仅解析/DEPARSE）。

### 5.4 `reku ast compare`

```text
reku ast compare <a> <b> [--ignore-comments] [--json] [--context=3]
```

- 规范化比较：忽略注释/空白/行列变化，按节点结构对齐（同型子节点 LCS/序列匹配），报告：
  - `added` / `removed` / `changed`（字段差异）/ `moved`（同一签名节点位置变化）；
- 用于：
  - 格式化/重构前后语义结构验证；
  - `DEPARSE` 往返验证（配合 `roundtrip`）；
  - 分支/提交间代码结构变化审阅；
- JSON 输出含每条差异的路径与两侧 range，便于工具消费。

### 5.5 `reku ast roundtrip`

```text
reku ast roundtrip <file|dir> [--json] [--forgiving=<file>]
```

- 流程：`src.AST` → `ast.DEPARSE` → 重新 `.AST` → 规范化结构比较（复用 `Diff`）；
- 输出：通过/失败/已知不兼容（如无法解析的文件、slang 模块、依赖外部 `use` 的上下文）分类；可维护 `known-fail` 列表；
- 用于 Reku 自身的 `fmt` 验证、RakuAST 版本升级前的回归检查。

### 5.6 `reku ast explain-error` 与 `reku ast reduce`

```text
reku ast explain-error <file> [--json]
reku ast reduce <file> --kind=parse-error|deparse-fail|roundtrip-fail
              [--max-seconds=30] [--out=<path>] [--json]
```

- `explain-error`：解析失败时给出文件、行、列、错误消息、出错行上下文（前后 2 行）、文本指针；若文件前缀可解析，附上“最后一个可解析语句的行号/节点类型”（**只读诊断，不改变 Rakudo 无容错解析的事实**）；若环境装有 Raku++，可选 `--with-rakupp` 给出其容错解析信息（不依赖）。
- `reduce`：**delta-debugging 最小复现**：
  - 目标：给定触发解析器/DEPARSE bug 的源码，自动缩小到仍能触发同一失败谓词的最小代码；
  - 谓词：内置 `parse-error`（`reku ast` 解析失败）、`deparse-fail`、`roundtrip-fail`，或 `--predicate-cmd='...'`（如 `raku -c`）；
  - 算法：先按行删减 → 按语句/子节点删减 → 按 token 块删减；每步带超时与 stderr 处理；只做 `-c`/解析/DEPARSE（不执行用户程序，除非显式 external predicate）；
  - 输出：最小源码 + 复现命令 + 原/缩减后行数与 token 数；可 `--json`。
- 该能力直接便利给 Rakudo 报 issue（RakuAST/DEPARSE 回归），是社区贡献型功能。

### 5.7 `reku ast stats`（可并入 dump --stats）

```text
reku ast stats <dir> [--json] [--top=20]
```

节点类型分布、每文件深度、解析失败列表、无 range 节点比例（用于发现 Schema 覆盖缺口）。

---

## 6. 关键实现要点

### 6.1 稳定字段投影

为 S/P 级节点写投影表（数据驱动，一处维护）：

```raku
our %FIELD-MAP =
    'RakuAST::Call' => { fields => <name args>, extractor => &call-fields },
    'RakuAST::IntLiteral' => { fields => <value>, extractor => &int-literal-fields },
    ...
```

- 提取器只用公开可读属性/方法（参考 `tools/probes/type-api-probe.raku` 的探测方式，新增 `docs/ast-api-probe.md` 记录每个节点字段访问法与版本差异）；
- 未知/无投影节点：`unsupported: true`；
- 每次 Rakudo 新版本发布跑语料 dump + schema 校验，字段缺失/报错立即暴露（相当于轻量 API 兼容探针）。

### 6.2 range 计算

- 优先使用 `RakuAST::Origin` / 节点 origin 获取源码范围（Reku::Parse 已有 origin 映射与 `line-of`/`column-of`）；
- 若节点无 origin，尝试 `text-of` 反查（注意同一文本多次出现时需结合遍历上下文，找不到则 `null`，不猜）；
- 输出 `range` 为 0 基行列 `[line, col]`；`from`/`to` 字符偏移供内部编辑使用（与 `Reku::Edit` 对齐）。

### 6.3 结构 diff 算法

1. 先比较根类型；递归对齐同类型子节点；
2. 子节点序列用签名（`type + 关键字段哈希`）做 LCS/Myers 对齐；未匹配的按类型归类为 added/removed；
3. 同签名但字段不同记为 changed；同签名位置不同记 moved；
4. `--ignore-comments`：忽略注释节点/字段；默认不忽略字面量值/名字；
5. 输出稳定排序（按路径/range）保证快照测试可复现。

### 6.4 往返检查

- 规范化函数 `canonical($ast)`：去除只与位置相关的字段（line/col/range 按需开关），保留 type/fields/children 结构；
- 对 `known-fail` 文件跳过并报告；每次 Rakudo 升级跑全语料并对比上次基线，生成“RakuAST/DEPARSE 可能回归”清单（可作为给 Rakudo 的 issue 素材）。

### 6.5 HTML 可视化

- 单文件 HTML，内联 CSS/JS，无外部 CDN、无网络请求；
- 布局：左侧源码（按行），右侧可折叠 AST 树；点击节点高亮源码 span，点击源码行高亮对应节点；顶部搜索/过滤（节点类型、文本）；
- 数据嵌入为 JSON（大文件可折叠/懒渲染）；`--out` 默认 `<file>.ast.html`；
- 可加 `--source-only` 等；不引入构建链。

### 6.6 与 Reku 其他模块的接口

- `Reku::AST::Serialize` 的节点/范围模型直接供后续 `Reku::Fix` / `Reku::Rename`（`TextEdit`）与 `Reku::Fmt` 验证使用；
- `reku ast compare` 可作为 `Reku::Fmt` 语义保真的补充检查；
- 不给 Precache 增加强依赖；Precache 如需结构信息继续走 `reku reach` JSON。

---

## 7. 测试与回归

新增测试（沿用 Reku `t/NN-*.rakutest` 编号与风格）：

- `t/18-ast-schema.rakutest`：Schema 字段、稳定子集、`unsupported` 降级、range 规则、JSON Schema 校验、确定性输出；
- `t/19-ast-cli.rakutest`：所有子命令 `--json` 契约、退出码、`ast shell` 基本交互（非交互管道）；
- `t/20-ast-diff-roundtrip.rakutest`：diff 增删改移、忽略注释、roundtrip 正反例、known-fail 处理；
- `t/21-ast-reduce.rakutest`：reducer 行/节点/ token 缩减、超时、外部 predicate（可选）、不执行用户程序；
- 语料回归：复用 `tools/corpus-regress.raku` 思路，新增 `tools/corpus-ast.raku` 对 Reku/raku-pm/Duckula 所有 `.raku/.rakumod/.rakutest` 做 dump + query + roundtrip + compare 自反；
- Schema 快照：`t/snapshots/rakuast-json/` 少量代表性文件，Rakudo 版本升级时人工评审差异。

---

## 8. 12 周路线图

| 周 | 工作 | 交付/验收 | 状态（2026-12-21，Reku 1.23.0） |
|---|---|---|---|
| 1–2 | `Reku::AST::Schema` + `Serialize` + `dump --format=json/jsonl` | `t/18` 全绿；S 级字段投影表 + probe 笔记；JSON Schema 文件 | ✅ 已完成：`Schema`/`Serialize`/`dump`（json/jsonl/tree/dot/mermaid/html + `--compact`/`--span`/`--out`/`--stable-only`/`--stats`）、`docs/rakuast-json-v1.schema.json`、`t/snapshots/rakuast-json/` 快照（`tools/ast-snapshot.raku`）与独立 `jsonschema` 校验（`tools/validate-ast-schema.py`） |
| 3–4 | `Query` + `at` + `show` + `shell` + CLI/JSON 契约 | `t/19`；`reku ast query 'Call[name=say]'` 可用；`t/13-contracts` 扩展 | ✅ 已完成：`Query`/`at`/`show`/`shell`（管道+交互）、`query --limit/--with-span`、目录批量、`t/19`/`t/20`；`t/13-contracts` 已纳入 AST 契约 |
| 5–6 | `Diff` + `roundtrip` + `compare` | `t/20`；对 Reku/raku-pm/Duckula 语料 roundtrip 报告与 known-fail 清单 | ✅ 已完成：`Diff`/`compare`（`--ignore-comments`/`--context` 源码上下文）/`roundtrip`（文件/目录、`--forgiving` known-fail）、`t/21`；全语料报告见 `docs/AST-CORPUS-REPORT-2026-12-21.md` |
| 7–8 | `Render`：tree/dot/mermaid/自包含 HTML | `reku ast dump file --format=html` 可用；大文件不卡死 | ✅ 已完成：tree/dot/mermaid/自包含 HTML + 行号、节点↔源码行点击联动、类型/字段/源码搜索、按需展开懒渲染；`t/22`/`t/33` |
| 9–10 | `explain-error` + `reduce` | `t/21`；用真实 RakuAST/DEPARSE 失败样例演示最小复现 | ✅ 已完成：`explain-error`（`--with-rakupp` 可选 Raku++ 诊断）+ `reduce`（内置谓词 + `--predicate-cmd` 外部谓词、`--max-seconds`/`--out`）；`t/22`/`t/33` |
| 11 | 语料全量回归 + 外部消费者 demo（Python/Rust 读 JSON 查询） | 零崩溃；Schema 校验通过；demo 可运行 | ✅ 已完成：`tools/corpus-ast.raku`（dump+query+compare 自反+roundtrip，`--forgiving`/`--json`）、`tools/ast-query.py` 外部消费者、独立 Python `jsonschema` 校验 |
| 12 | 文档/示例/semver 发布（Reku 次版本号）+ 性能收尾 | README/Changes/契约文档更新；发布 1.7.0 或 2.0.0 | ✅ 已完成：README/Changes/本路线图状态同步至 1.23.0；`t/13-contracts`/`t/33-ast-completion.rakutest` 收尾 |

**最小可演示闭环**：第 2 周 `reku ast dump --format=json` + HTML；第 6 周 `compare`/`roundtrip`；第 10 周 `reduce` 自动把样例缩成最小复现。

---

## 9. 验收指标

| 指标 | 目标 |
|---|---|
| Schema 覆盖 | S 级节点字段投影 100% 有文档与夹具；所有语料文件 dump 不崩溃，未知节点正确降级 `unsupported` |
| 确定性 | 同文件同 Rakudo 环境下两次 dump 字节一致（快照可测） |
| 往返 | 稳定子集语料 roundtrip 100%；全语料 ≥ 95%（其余 known-fail 带原因） |
| 查询/定位 | `query` 对 10 类常用查询结果与手写 AST 遍历一致；`at file:line:col` 返回正确最内层节点 |
| Diff | 对注入的增/删/改名/移动用例识别准确；忽略注释不误报 |
| Reducer | 典型失败样例缩减到 ≤ 10 行且仍复现；超时可退出；不执行用户程序（默认） |
| 外部消费 | 至少 1 个非 Raku 小工具（Python/Rust）读取 `rakuast-json` 完成查询 demo |
| 性能 | 单文件 1000 行 dump/search < 1s；大目录支持并行/流式不爆内存 |
| 契约 | 所有 `--json` 输出进入契约测试；旧 Reku 命令输出不破坏 |

---

## 10. 风险与边界

| 风险 | 应对 |
|---|---|
| RakuAST 节点 API/字段在 Rakudo 版本间变化 | 稳定子集 + 投影表单点维护 + probe 脚本 + 语料 dump 回归；字段缺失降级 `unsupported`，报错暴露而非静默 |
| 部分节点没有可用 range/origin | `range: null` + 文档说明；尽量从 parent/text 推断并标 `range_estimated`（不默认猜测） |
| 大文件/大仓库内存与耗时 | 扁平 JSON、流式 JSONL、目录并行（复用现有 fork/波次模式）、按需 `--span` |
| `explain-error` 被误解为容错解析 | 文档与输出明确“只读诊断辅助，Rakudo 仍会报错”；不改变 compiler 行为 |
| Reducer 执行外部命令的安全 | 默认只跑解析/DEPARSE；外部 predicate 需显式开启并提示风险；超时/子进程清理 |
| 与 Raku++/ASTQuery 功能重叠 | 我们主打 Rakudo 原生 RakuAST + Reku 生态集成 + JSON 契约 + 稳定子集 + reducer；对照可选，不依赖 |
| 范围膨胀成 LSP/编辑器 | 只做 CLI/JSON/静态 HTML；编辑器由外部消费 JSON |

---

## 11. 与既有文档/计划的关系

- 对应此前《Raku 改进方案》中的 **W1（RakuAST 稳定契约的实践消费者）、W2（快照/往返测试）、W4（序列化 v1）**，但落在 Reku 侧、以工具形式交付，不依赖核心团队排期；
- `Reku::Edit`/`Fix`/`Rename`（见 `docs/AUTO-FIX-ROADMAP.md`）可复用本方案的节点范围/文本编辑接口与 `compare` 语义保真检查；
- Precache 的 `Reku::Reach` 消费接口保持不变；本方案的 `ast` 子命令新增独立命令族，不影响现有 `reach/lint/fmt/types/check` 契约。
