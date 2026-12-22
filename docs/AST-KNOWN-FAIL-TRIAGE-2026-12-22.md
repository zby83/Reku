# AST 语料 known-fail 分类与最小化（2026-12-22）

输入：`docs/AST-CORPUS-REPORT-2026-12-21.md` 中 3 条 Rakudo DEPARSE known-fail（当时
`known_fail=3`：Reku 2 条 + 外部仓库 raku-pm 1 条）。
目标（Wave 1 / K2）：分类 + 最小化 + 更新清单/回归，**不降低严格断言**。

结论速览：3 条 known-fail 归并为 **2 个独立的 Rakudo RakuAST/DEPARSE 上游缺陷**；
Reku 自身两处已通过改写源码规避（roundtrip 严格通过），清单缩减为 1 条（仅剩不可改的
外部仓库 raku-pm）；上游缺陷最小复现已固化为回归断言。

| 编号 | 最小触发 | 层次 | 影响条目 | 处置 |
|---|---|---|---|---|
| RK-1 | `my $x = "A"; say "$x\::$_";` | 转义层：DEPARSE 丢掉 `\` | `lib/Reku/Parse.rakumod`、`lib/Reku/Fmt/Source.rakumod` | Reku 源码改拼接规避；清单移除；保留上游复现断言 |
| RK-2 | `say %%` | DEPARSE 输出层：`%%` 项输出成 `%state %` | `lib/RakuPM/Client/Query.rakumod` | 外部仓库不可改，known-fail 保留；保留上游复现断言 |

环境：Rakudo 2026.11（`raku --version`），Windows + git-bash；解析原始文件均成功，
`dump/query/compare` 自反均为 0 失败，仅 roundtrip 的**重解析**阶段失败。

## RK-1：`\::` 转义在 DEPARSE 中丢失

分类：**DEPARSE 字符串插值转义缺陷**（不是解析器缺陷，也不是 Reku 规范化缺陷）。
双引号内 `"$x\::$_"` 的 `\` 用来阻止 `$x::` 被当成包限定变量；DEPARSE 原样输出
`"$x::$_"`，重解析时报 `Malformed lookup of ::$_`。

最小复现（2 行）：

```raku
my $x = "A"; say "$x\::$_";
```

最小化结果（`DEPARSE` → 重解析）：

```text
DEPARSE: my $x = "A"; say "$x::$_";
REPARSE FAIL: Malformed lookup of ::$_
```

一条命令复现（不写任何临时文件）：

```bash
raku -e 'my $s = q{my $x = "A"; say "$x\::$_";}; my $d = $s.AST.DEPARSE; say $d; say so try { $d.AST; True } // $!.message.lines[0]'
```

原语料命中：`lib/Reku/Parse.rakumod:321`（`"$name\::$_" !(elem) $declared`）与
`lib/Reku/Fmt/Source.rakumod:182`（同一写法）。同文件里不紧跟变量的 `"$ctx\::"`
（如 `Parse.rakumod:270/276/284`）DEPARSE 后是 `"$ctx::"`，重解析仍合法，未触发该缺陷，
但属于同一脆弱写法。

规避（不改断言，只改写法，语义等价）：把依赖 `\::` 转义的插值改成显式拼接：

```raku
# 之前： "$ctx\::" / "$name\::$_"
# 之后： ($ctx.chars ?? ($ctx ~ '::') !! '') / ($name ~ '::' ~ $_)
```

## RK-2：`%%`（空哈希项）被 DEPARSE 成非法 `%state %`

分类：**DEPARSE 项/字面量输出缺陷**。注意：原报告里写的 “`%(...)` hash literal” 不是
最小触发——最小化显示普通 `%()` / `%(:a(1))` / `%(a => 1)` 均能正确回写，只有
`%%`（空哈希项）会被输出成看似 `state` 变量的 `%state %`，重解析报
`Variable '%state' is not declared`（原语料是 `Query.rakumod:505`
`my %prov = $d.meta<provides> // %%;`）。

最小复现（1 行）：

```raku
say %%
```

一条命令复现：

```bash
raku -e 'my $s = q{say %%}; my $d = $s.AST.DEPARSE; say $d; say so try { $d.AST; True } // $!.message.lines[0]'
```

对照验证（以下均**正常**，不触发）：

```bash
raku -e 'for q{say %()}, q{say %(:a(1))}, q{say %(a => 1)}, q{say %%} -> $s { say $s ~ " => " ~ $s.AST.DEPARSE }'
```

处置：`lib/RakuPM/Client/Query.rakumod` 属外部仓库 raku-pm，本轮只读不改，条目保留在
`tools/corpus-ast-known-fail.txt`（`--forgiving` 仍按相对路径匹配）。
Reku 自研容错层面**不做**把 `%state %` 猜回 `%%` 的字符串后处理——那会掩盖上游缺陷并
可能掩盖其他真实错误。

## 清单与回归更新

- `tools/corpus-ast-known-fail.txt`：删去 `lib/Reku/Parse.rakumod`、
  `lib/Reku/Fmt/Source.rakumod`；保留 `lib/RakuPM/Client/Query.rakumod`；新增 RK-1/RK-2
  分类、最小复现与“上游修复后应删除条目”的说明（清单带 bug 编号，不再只是裸路径）。
- 新增 `t/35-ast-known-fail.rakutest`：
  1. 清单不含 `lib/Reku/` 条目、仍含 raku-pm 条目；
  2. `Reku::AST::Diff::roundtrip-source` 对 Reku 两个文件**严格**（无 forgiving）通过；
  3. RK-1 / RK-2 的最小复现仍复现（DEPARSE 输出错误且重解析失败）——Rakudo 修复后该
     测试会失败，提示删除豁免/更新本文件（防空转的 known-fail 过期检测）。
- 未改动任何已有的严格 roundtrip 断言，未新增 forgiving 模式，未扩大豁免面。

## 给上游的最小报告要点（Rakudo）

1. RakuAST::QuotedString / 插值 DEPARSE 丢失 `\::` 转义：`q{my $x = "A"; say "$x\::$_";}.AST.DEPARSE`
   输出 `"$x::$_"`，重解析 `Malformed lookup of ::$_`（期望保留 `\` 或改写成等价表达式）。
2. `%%` 项 DEPARSE 输出 `%state %`：`q{say %%}.AST.DEPARSE` 应输出 `%()`（或 `%%`），
   现状输出非法 `%state %`，重解析 `Variable '%state' is not declared`。
