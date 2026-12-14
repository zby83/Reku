# Phase 0 探测笔记：RakuAST 类型节点 API 对照（2026-12-14 实测）

> 环境：Rakudo Star 2026.11 / Windows，RakuAST 默认解析器。
> 探针：`tools/probes/type-api-probe.raku`（全部结论可重放验证），
> 完整输出存档 `tools/probes/README-type-api-probe-output.txt`。
> 解析统一走 `Reku::Parse`（Reku::Parsed），探针只消费 `.ast` / `.text-of`。

## 0. 通用地基结论（探针过程踩出的三处新坑）

| # | 结论 | 证据 |
|---|---|---|
| G1 | **`::('RakuAST::Xxx')` 动态查找失效**，返回 `Any`；裸名引用可用 | 探针 0 段首版空输出；mstest 单测 `class defined? False / name=Any` |
| G2 | **try 块内表达式是 sink 上下文，末表达式丢值**：`my $r = try { $a ~~ $b }` 得 `Any`，`try { ...; CATCH {} }` 同病。必须 `try { $r = ... }` 赋值进块内 | 探针 5/6 段两轮对比：假 Any/全 ❌ → 真值 Bool::True/False |
| G3 | **类级 `.can` 有 ≠ 实调有效**（见 6. 失败点登记的伪 ✅）；API 面以 `.^methods(:local)` 普查 + 实调双重为准 | `CompUnit.statements`：can ✅，实调 Nil |

方法面普查口径：`.^methods(:local)` 过滤 `IMPL-*/PERFORM-*/PRODUCE-*/set-*/add-*`
内部方法。全量清单见存档输出 0 段。

## 1. RakuAST::Parameter 类型提取 ✅ 可行

| 探测点 | 实测 |
|---|---|
| 类型标注 | `.type` 有。裸类名 → `RakuAST::Type::Simple`（`.name` → RakuAST::Name）；`Int:D` → **`RakuAST::Type::Definedness`**（属性 `base-type` + `definite` Bool） |
| :D/:U 后缀 | ✅ `Type::Definedness.definite`（True=:D，False=:U） |
| where 子句 | ✅ `.where` → 表达式 AST（`Rat $b where * > 0` → `ApplyInfix`；`where { $_ > 0 }` → `Block`） |
| 默认值 | ✅ `.default`（有则 AST 节点，无则 Nil） |
| named/slurpy/optional | ✅ `.named`（Bool）、`.slurpy`、`.optional`；具名参数名走 `.names`（List，`:$e!` → `("e")`） |
| coercion 类型 | `.type` 上 `Type::Simple.is-coercive`（方法面在案，`Int(Str)` 形态待后续细查） |
| subset 引用 | ✅ `.type` 就是 `Type::Simple`（名字指向 subset；subset 定义节点见下） |
| ❌ 无此方法 | `coercion-type` / `post-constraint`（where 就是 `.where`）/ `default-value`（是 `.default`）/ `name`（参数名走 `.names` + `.target`）/ `kind` / `scope` |

subset 声明本体：census 实测为 **`RakuAST::Type::Subset`**（不是
`RakuAST::Subset`），有 `.name` / `.where` / `.of`（=`Trait::Of`，
其 `.type` 给出基类 `Type::Simple`）/ `.scope` / `.resolution`。
`subset Pos of Int where * > 0` → Type::Subset 完整可提取基类与谓词。

**给 Phase 1 的定论**：参数标注提取 API 面完备——
`param.type` → (Type::Simple | Type::Definedness | Type::Subset 引用)，
+ `.where` / `.default` / `.named` / `.slurpy` / `.optional` / `.names`。

## 2. VarDeclaration 形态 ✅ 可行

`RakuAST::VarDeclaration::Simple`（实测方法面）：

| 探测点 | 实测 |
|---|---|
| type | ✅ `.type`（无标注 → Nil；有 → Type::Simple/Definedness/Subset） |
| where 约束 | ✅ `.where`（`my Rat $c where { $_ > 0 }` → `Block`） |
| 初始化器 | ✅ `.initializer` → `RakuAST::Initializer::Assign`（`.is-binding` 区分 `=` 与 `:=`） |
| scope/sigil/twigil/name | ✅ 全有；`.declaration-kind = "symbol"` |
| **容器 vs 值类型**（DESIGN §4.2 的坑） | ✅ **`.container-type` / `.original-type`** 双轨在案；`my Int $a` 下 original-type=Type::Simple(Int)、container-type=Nil。Phase 1 容器语义区分就走这对外属性 |
| ❌ 无此方法 | `constraint` / `post-constraints` / `coercion-type` / `is-assignment`（初始化语义在 `.initializer.is-binding`） |

`constant` 走 **`VarDeclaration::Constant`**（`.sigil = "F"`，无 type/where）。
隐式文档变量 `$=pod` 等是 `VarDeclaration::Implicit::Doc::*` 四类：
**无 origin**（`text-of` 会炸），方法面几乎全空——types 遍历时直接跳过。

## 3. ApplyInfix 赋值 + 方法接收者链 ✅ 可行（形态出乎意料）

**赋值判断不走 `.op`**（无此方法），走 `.infix`：

- `$x = $x + 1` → `ApplyInfix.infix = RakuAST::Assignment`（**独立节点类**）
- `$x + 1` → `ApplyInfix.infix = RakuAST::Infix`
- 左右侧：`.left` / `.right` ✅

赋值检测口径：`$n ~~ RakuAST::ApplyInfix && $n.infix ~~ RakuAST::Assignment`。
注意已知坑「`.=` 是 ApplyDottyInfix + DottyInfix::CallAssign」——
dotty 赋值是另一条路径，检查器两条都要认。

**方法接收者链不在 Call::Method 上**：`RakuAST::Call::Method` 无
`.invocant`（类级 `.can` 伪 ✅，实调无此方法），只有 `.name` / `.args`。
真正的结构是两层：

```
ApplyPostfix            # 外壳
  .operand  = 接收者（Var::Lexical 或里层 ApplyPostfix）
  .postfix  = Call::Method（.name=方法名, .args=ArgList）
```

`$o.bar(4).baz` → ApplyPostfix(.operand=ApplyPostfix($o, bar(4)), .postfix=baz)。
**接收者链算法**：沿 `ApplyPostfix.operand` 一路向下，收集每层
`.postfix` 的 Call::Method。Hash 下标 `%h<key>` 也是 ApplyPostfix
（postfix=Postcircumfix::LiteralHashIndex），赋值目标提取同样适用。

## 4. multi / proto / only 形态 ⚠ 可行但换识别口径

**`RakuAST::Multi` 类不存在**（连同 RakuAST::Subset 也不存在——subset
是 `Type::Subset`）。only/proto/multi/普通 sub 在 AST 全是
`RakuAST::Sub`，`.declarator` 五个样例全返回 `"sub"`，**无区分度**。

识别口径（Phase 2 multi-no-match 检查用）：

- **proto**：body 含 `RakuAST::OnlyStar`（census 实测 `{*}` 是独立节点类），
  或 `Sub.signature` 带 `(|)`；
- **multi 候选**：同名 multi Sub 收集成组（`$s.name` 相等 + 非 proto）；
  「是否 multi」AST 层没有显式标记，保守做法：同名 ≥2 个候选当 multi 组
  （宁漏勿误：单个候选的 proto-only 组不报）；
- `.is-stub` 可用（判 `...`/`!!!`/`????` 桩）。

## 5. 类型格：静态 ~~ 可比性 ✅（全矩阵，一轮真值）

方向 `$a ~~ $b`（= `$b.ACCEPTS($a)`，读作「$a 满足 $b 吗」）：

| $a | $b | 结果 | 解读 |
|---|---|---|---|
| Int | Mu | True | 顶可以 |
| Mu | Int | False | 顶不满足具体类（未知 ≠ 满足） |
| Int | Int | True | 自反 |
| Int:D | Int | True | :D 子格向基类 True |
| Int | Int:D | False | 基类不满足 :D（**方向不对称，检查器语义核心**） |
| Int:U | Int | True | :U 对基类 True |
| Int | Any | True | 父类方向 |
| Any:D | Int:D | False | 无关类 False |
| Pos(subset) | Int | True | subset 向基类 |
| Int | Pos | **X::X::Numeric::Uninitialized** | 基类向 subset **抛异常**（where 对类型对象求值炸） |
| Pos | Pos | True | 自反 |
| Rat | Int | False | 无关类 False |
| Int(Str) | Int | True | coercion 对左操作数 |
| Int(Str) | Str | False | coercion 不满足目标参数类型（单边） |
| Int | Int(Str) | True | coercion 反向 True |

**给 Phase 1 的定论**：

- `~~` 是现成的类型格比较器，赋值检查 = `$rhs-type ~~ $lhs-type`；
- **陷阱**：反向比较（基类 ~~ 带 where 的 subset）会**抛
  X::Numeric::Uninitialized 而非 False**——subtype 静态比较必须先
  走结构判断（Type::Subset.of 提取基类再比），不能拿运行时 `~~`
  硬闯（这正好是 DESIGN「检测不确定不报」要拦的点）；
- `Mu ~~ Any` → False 是「未知类型不满足」的正确语义，宁漏勿误
  的保守判断直接沿用：右类型未知（Mu）时放行。

## 6. 失败点登记（ROADMAP 要求：不假装完备）

| 项 | 登记 |
|---|---|
| `RakuAST::Multi` | ❌ 不存在。multi 识别靠同名 Sub 分组 + proto 用 OnlyStar |
| `RakuAST::Subset` | ❌ 不存在。是 `RakuAST::Type::Subset` |
| `CompUnit.statements` | ⚠ 类级 can 伪 ✅，实调 Nil。遍历走 `visit-children`（已有 G3） |
| `RakuAST::Grammar.parse` | ❌ 无 `.parse`（parse 入口是字符串 `.AST` / Reku::Parse 口径） |
| `Parameter.coercion-type` | ❌ 无。coercion 形态走 `Type::Simple.is-coercive` + 待细查 |
| `Parameter.post-constraint` | ❌ 无。where 统一在 `.where` |
| `ApplyInfix.op` | ❌ 无。用 `.infix ~~ RakuAST::Assignment` |
| `Call::Method.invocant` | ❌ 无。接收者在 ApplyPostfix.operand |
| `::('RakuAST::Xxx')` 动态查找 | ❌ 失效返回 Any（G1）——**写代码严禁动态类名查 RakuAST** |
| Deparse 碎片化 | ⚠ 对子节点 deparse 大多失败（Deparse 要整树），探针里仅作展示；fmt 的保真结论不受影响（那是整树 deparse） |
| `VarDeclaration::Implicit::Doc::*` | 无 origin、方法面近全空——遍历跳过 |

## 7. Phase 1 落地清单（本笔记的直接产出）

1. 类型节点三形态判别：Type::Simple（查 `.name`/`.is-coercive`）/
   Type::Definedness（`.base-type`+`.definite`）/ Type::Subset 引用（按名查
   本文件 `subset` 声明表）；
2. 符号表提取：VarDecl（`.type`/`.where`/`.scope`/`.name`/`.container-type`
   /`.original-type`）+ Parameter（同款 + `.named`/`.slurpy`/`.optional`）；
3. 赋值点定位：`ApplyInfix.infix ~~ RakuAST::Assignment`，左值 Var/ApplyPostfix；
4. 方法调用点：ApplyPostfix.operand 链 + Call::Method(.name/.args)；
5. `~~` 当 join 判定器 + subset 结构比较（防 X:: 异常路径）；
6. `declaration-kind="symbol"` 过滤 Implicit::Doc 噪声节点。
