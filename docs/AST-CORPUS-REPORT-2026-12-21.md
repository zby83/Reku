# Reku AST 全语料回归报告（2026-12-21）

- 工具：Reku 1.23.0 `tools/corpus-ast.raku`
- 环境：Windows 11 / Rakudo 2026.11 / MoarVM 2026.11
- 命令：

```text
raku tools/corpus-ast.raku --corpus=reku,raku-pm,duckula --jobs=8 \
  --forgiving=tools/corpus-ast-known-fail.txt \
  --json=<report.json>
```

- 方法：每个源文件在干净子进程中执行：
  1. `Reku::Parse::parse` 解析；
  2. `Reku::AST::Serialize::serialize`（rakuast-json-1 dump）；
  3. `Query::query($doc, '*')` 计数应等于节点总数；
  4. `Diff::diff-docs($doc, $doc)` 自反应 `equal`；
  5. `Diff::roundtrip-source`（`.AST → .DEPARSE → .AST`）结构往返对比。
- 范围：本机 3 个真实语料 **395** 个 Raku 源文件（Reku / raku-pm / Duckula）。

## 1. 总览

| 语料 | 文件 | 解析成功 | parse_errors | roundtrip 通过 | known-fail | unexpected | compare 失败 | query 失败 | 崩溃 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reku | 80 | 80 | 0 | 78 | 2 | 0 | 0 | 0 | 0 |
| raku-pm | 206 | 206 | 0 | 205 | 1 | 0 | 0 | 0 | 0 |
| Duckula | 109 | 109 | 0 | 109 | 0 | 0 | 0 | 0 | 0 |
| **合计** | **395** | **395** | **0** | **392** | **3** | **0** | **0** | **0** | **0** |

- 解析成功率：**395 / 395 = 100%**
- dump / query / compare 自反：**零失败**
- roundtrip 通过率：**392 / 395 = 99.24%**（目标 ≥ 95%，其余 3 个均带原因列入 known-fail）
- 退出码：`0`（`ok=true`）

## 2. 往返归一化说明

`Reku::AST::Diff::canonical-roundtrip-doc` 只在 **roundtrip 对比**时归一化
Rakudo `DEPARSE` 的已知等价改写（普通 `diff-docs` 口径不变）：

- `:$x`（`ColonPair::Variable`）↔ `:x($x)`（`ColonPair::Value` + 括号包装链）；
- 正则 `/... $/` 与 `/... $ /` 的 `Regex::WithWhitespace` 包装层、单子节点
  `Regex::Sequence`、`'x'`（`Regex::Quote`）↔ `x`（`Regex::Literal`）；
- 纯字面量字符串（`q{...}` 被切段）合并为单一 `QuotedString`/`StrLiteral` 文本；
- `.Str`（`Term::TopicCall`）↔ `$_.Str`（`ApplyPostfix` + `Var::Lexical($_)`）；
- 冗余单表达式 `Circumfix::Parentheses` / `SemiList > Statement::Expression` 包装；
- 匿名类型/参数名 `<anon|N>` 计数器归一化为 `<anon>`；
- `DEPARSE` 丢掉的末尾 `Statement::Empty`。

此外 `roundtrip-source` 在同进程重解析撞上 `unit module` 导出符号碰撞时，
自动改用干净子进程重解析（保留项目 `lib` 与 `$*PROGRAM` 上下文），
仅当干净子进程仍无法解析时才计入重解析失败。

## 3. known-fail 明细（3 个，全部是 Rakudo DEPARSE 自身缺陷）

清单文件：`tools/corpus-ast-known-fail.txt`。这些文件原始解析、dump、query、
compare 自反均通过，失败仅发生在 `DEPARSE` 产物重解析阶段：

| 文件 | 阶段 | 原因 |
|---|---|---|
| `Reku/lib/Reku/Parse.rakumod` | reparse | DEPARSE 把双引号内 `"$name\::$_"` 的 `\` 丢掉 → `"$name::$_"`，重解析报 `Malformed lookup of ::$_` |
| `Reku/lib/Reku/Fmt/Source.rakumod` | reparse | 同一处 `"$name\::$_"` DEPARSE 缺陷 |
| `raku-pm/lib/RakuPM/Client/Query.rakumod` | reparse | 哈希字面量 `%(...)` 被 DEPARSE 成非法 `%state %`，重解析报 `Variable '%state' is not declared` |

## 4. 结论

1. 3 个真实项目的 395 个源文件均可被 Reku 解析并完成 `rakuast-json-1` 序列化；
2. AST 查询、自反 diff 零失败、零崩溃；
3. 往返结构对比经等价归一化后达到 **99.24%**，超过路线图 ≥ 95% 验收线；
4. 剩余 3 个 known-fail 已逐条登记原因，属于 Rakudo RakuAST/DEPARSE 缺陷，
   待上游修复后删除清单条目即可。
