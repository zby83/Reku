# 最小容错解析选型调研（tree-sitter-raku / Raku++ 对比，2026-12-22）

任务：K3（P3）——评估是否可借用现成解析器，为 Reku 的 AST 扫描/迁移在“源文件有语法错误”
时提供**最小容错解析**（跳过坏语句、继续产出部分 AST/诊断），而不是整体失败。
结论先行：**两个候选都不适合直接充当 Reku 的容错解析层**；建议留在 RakuAST 上做语句级
恢复（见“建议”），把 Raku++ 只当可选的外部校验/对照工具。

## 候选事实（2026-12-22 核对，来源为各自仓库/官网文档）

| 维度 | tree-sitter-raku (acrion/tree-sitter-raku) | Raku++ (ash/rakupp，raku.online) |
|---|---|---|
| 定位 | Helix 编辑器语法高亮用 Tree-sitter 语法 | 从零实现的完整 Raku 语言（C++17，手写 lexer/parser/tree-walking 求值器，可编译原生二进制、WebAssembly） |
| 语法来源 | `tree-sitter-perl` 的分支；README 明确说改动 “minor”：改名 perl→raku、在 `lib/unicode_ranges.js` 与 `src/grammar.json` 允许连字符标识符（如 `my $variable-name`）等 | 自研 parser，不复用 Rakudo 代码；以 Roast 为语言目标（README 声称 v5.12.0 通过 1,425/1,425 Roast 文件、219,395/219,395 测试） |
| Raku 覆盖 | 仅面向高亮的 Perl 语法近似：无 Raku 的 `unit module`、`grammar/token/rule`、`=begin pod` 全套、Raku quoting、Junction/whatever 等专门建模 | 语言层面接近完整（含类/角色/grammar/regex/multi/junction/并发） |
| 容错能力 | Tree-sitter 运行时本身支持 ERROR 节点与增量重解析；但这是“语法近似”下的 ERROR，Raku 合法结构会被大面积误报，不能区分“真错”与“语法没实现” | CLI 文档（docs/guide/CLI.md）只描述 `-c`/`--lint`/`--json` 诊断（按行、无列号）与 `--ast`/`--ast-roundtrip`（后者是“AST 过 precomp 缓存格式”的往返，不是源码回写）；**文档未提供错误恢复/多处报错/部分 AST 接口** |
| AST 模型 | 通用 CST 节点（TSNode），不是 RakuAST；无 Raku 语义信息（作用域、导出、类型） | 自有 AST（`--ast` / `--target=ast`），不是 RakuAST；与 Reku 的 `Reku::AST::*`/RakuAST JSON v1 不兼容 |
| 集成成本 | 需引入 Node/cc 工具链编译 grammar + tree-sitter 运行时绑定；且只能做高亮/粗结构 | 二进制可装（Windows 有 install 脚本），但作为独立实现与 Rakudo 语义/诊断存在偏差风险（如位置只有行号），且解析失败行为未文档化 |
| 结论 | 不能作为容错 Raku 解析器；最多做编辑器高亮的参考 | 可做**快速独立对照/校验器**（`-c --json` 与 `--lint --json`），不能提供“部分 AST”，不建议作为 Reku 解析后端 |

来源：
- https://github.com/acrion/tree-sitter-raku （README：fork 自 tree-sitter-perl；改动为高亮向的连字符等）
- https://raku.online/ 与 https://github.com/ash/rakupp 的 `README.md`、`docs/guide/CLI.md`
  （版本 v5.12.0 / 2026-12-09；`-c --json`、`--lint --json` 诊断；`--ast`、`--ast-roundtrip` 定义）

## 评估要点（针对 Reku 的需求）

1. **需求是“真 Raku 语义 + 局部恢复”**：Reku 的 6.e 迁移建议与 AST diff/roundtrip 依赖
   RakuAST（`Reku::Parse` 走 Rakudo 编译器 + `RakuAST`）。换用任何非 RakuAST 解析器都会让
   `recipe` 判定、`canonical-roundtrip` 与 JSON v1 schema 全部失真，收益（容错）抵不过语义丢失。
2. **tree-sitter-raku 的“容错”是假阳性来源**：其语法是 Perl 的近似而非 Raku 子集，遇到
   Raku 特有结构会产出 ERROR 节点；用它跳过坏语句会把大量合法 Raku 文件误判为错误文件。
3. **Raku++ 有能力但缺少所需接口**：它有完整语言实现与 AST dump，但公开文档没有任何
   “解析失败后继续/返回部分 AST/多错误”的承诺；其 `--lint --json` 只能作为外部诊断对照，
   且位置信息仅到行。若将来它提供可嵌入的恢复式解析 API，可再评估作为第二意见。

## 建议（Wave 2 可落地的“最小容错”路线，留在 Reku 内）

1. **语句/声明块级跳读**：复用 Reku 现有括号/引号/注释扫描（`Reku::SourceFiles` 与
   AST reduce 已有块切分逻辑），按顶层声明块切分源码；逐块 `Reku::Parse`，失败块记录
   `parse_error`（行号+消息）并用占位符（如 `# <reku:unparsed N>`）替换后再尝试解析后续块。
   产出 `partial` 标记与错误清单，供 migrate/report 以“文件级降级但句级继续”模式消费。
2. **最小化失败单元**：对失败块做行级二分/去语句（可复用 `reku ast reduce` 的 delta 归约思想），
   输出最小复现片段，便于 known-fail 分类（同 K2 流程）。
3. **严格性不降级**：默认扫描仍是严格整文件解析；容错模式需显式开关（例如
   `--tolerant`）并在报告里分栏 `parsed_full / parsed_partial / failed`，不允许容错结果混入
   严格通过率。
4. **外部对照（可选）**：CI 里用 Raku++ `-c --json` 对抽样文件做双引擎诊断对照，只做
   信号不做门禁；不引入 tree-sitter-raku 依赖。

## 未决/待验证

- 未在 Windows 上安装 Raku++ 实测其 `-c --json`/`--lint --json` 对坏文件的恢复行为（本轮
  P3 仅做文档与源码级调研；若 Wave 2 需要，先做 3 个坏文件小样验证）。
- Raku++ 许可证未在本文核对（GitHub API 匿名查询被限流）；引入前需法务/许可证确认。
