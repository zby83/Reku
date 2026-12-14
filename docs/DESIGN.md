# Reku 设计文档（v1 蓝图）

> 本文档 = 设计定稿。交接续接、扩容、协作者上手，先读这份。

## 0. 定位一句话

**Reku = Raku 语言的静态工具集**（解析/检查/格式化/渐进类型）。
与 RakuPM 正交：RakuPM 管包，Reku 管语言。渐进式路线——100% 保留
原生语法，不碰语言核心，只补工具。

命名：`App::rak` 已被 lizmat 的 Raku 代码搜索工具占用，故另名 **Reku**
（生态无撞名，2026-12-14 查证）。作者：skyter10086。

## 1. 设计原则（从 raku-pm lint/fmt 两轮实战沉淀，不可退让）

1. **宁可漏报，绝不冤枉动态惯用法**。误报会杀死渐进工具的信任——
   lint 的防假绿纪律（每条规则必有阴性对照测试）在这里同样生效。
2. **解析不执行顶层代码**（与 `raku -c` 同语义；BEGIN/CHECK 会跑——
   这是 RakuAST compile 的固有行为，文档必须明示）。
3. **每文件一个子进程 + 波次并行**。RakuAST 同进程重复解析会撞包声明
   （forget-packages 已解但子进程隔离仍是批量场景的第一道防线）。
4. **检测不确定时一律不报**（宁漏勿误）。
5. **基线棘轮**：静态建议类检查必须配 baseline（存量豁免、只拦新增），
   否则存量恒红逼人绕过门禁。
6. **静态说错 ⟺ 运行时真错**：typecheck 的测试套件可以做「对拍」——
   这是 lint/fmt 都没有的可对照真值，是 Reku 质量主张的核心。

## 2. 模块构成（Reku 命名空间）

```
Reku::SourceFiles   ✅ v0.1.0  源文件发现（lib/bin/t/tools/xt + 根散落）
Reku::Parse         ✅ v0.1.0  文本→RakuAST + forget + 定位辅助
Reku::Fmt           📋 路线图  格式化（七规则 + 保真双检）
Reku::Lint          📋 路线图  静态检查（四规则 + baseline）
Reku::Types         📋 路线图  渐进类型检查（主菜，见 §4）
Reku::Stubs         📋 路线图  依赖 API 签名提取 + typecache
Reku::CLI           📋 路线图  reku 命令（check/fmt/lint/types/reveal）
```

## 3. 从 raku-pm 迁移（fmt/lint）的操作要点

raku-pm 已有生产质量的 lint（四规则+baseline+staged）与 fmt（七规则
+保真双检），**迁移而非复制**：

- 源：`raku-pm/lib/RakuPM/{Lint,Fmt,Fmt/*,SourceFiles}.rakumod` +
  `t/{lint,fmt,fmt-fidelity}.t`
- 改名 `RakuPM::` → `Reku::`；`SourceFiles` 已有 Reku 版（以它为准，
  raku-pm 侧的差异：扩展名出处不同——Reku 内联清单，raku-pm 引
  `Distribution.module-extensions`）
- baseline / --staged / CHILD-DRIVER / Proc::Async 波次坑（Array 缓冲、
  X::Proc::Unsuccessful try、$*PROGRAM=-e）全部随迁
- 迁移完成的验收 = raku-pm 现有测试在 Reku 侧全绿 + 对拍 Duckula 语料
- raku-pm 之后可反向「换芯」（use Reku::Lint 薄壳），届时再议，v1 不耦合

## 4. Reku::Types 设计（mypy 的 Raku 版，本项目主菜）

### 4.1 定位

Raku 类型语法原生就是渐进的，但全部是运行时检查。Types 把**已存在的
注解前置到静态期**：无注解代码零报错；有注解的「类型岛」内全查。

### 4.2 类型模型

- 类型格节点 = `类名 + Definedness(:D/:U) + 可选 subset 细化`；
  顶 `Mu`（未知），底 = 空集（不可达）；join 用 Raku 原生 union
- subset 静态化：`subset Pos of Int where * > 0` 视为 `Int` 细化；
  where 谓词 v1 只对字面量实参做符号求值，变量实参放行（宁漏勿误）
- 推断（自底向上）：字面量→类型；标注→声明；方法调用→接收者类型 +
  `.^can` 静态查询候选签名→返回类型；容器语义区分
  `my Int $x`（容器约束）vs `my $x = Int`（值绑定——lint/fmt 踩过的坑）
- 流敏感收窄：`if $x ~~ Int` / `with` / `defined` → 分支内细化、
  else 排除（TypeGuard 的 Raku 原生等价物，智能匹配是 Raku 强项）

### 4.3 v1 裁剪（防假阳性的关键决策）

| 特性 | v1 决策 |
|---|---|
| Junction | 视为 Mu，不检查 |
| EVAL / 运行时元编程 | 结果 = Mu，下游不查 |
| 隐式数值转换（'5' + 1） | **不报错**（Raku 特性，报了冤枉动态惯用法） |
| multi-dispatch | 静态候选解析：零候选→报错；歧义→警告（最大价值点） |
| role composition | 只看 `~~` 可匹配性，不展开方法集 |
| 跨文件类型流 | Phase 3（Stubs + typecache） |

### 4.4 检查点与错误码

五类：`assign`（赋值兼容）、`arg-type`（实参兼容，含具名/slurpy/coercion）、
`return-type`（返回兼容）、`no-method`（方法存在性）、`multi-no-match`
（multi 候选解析）。外加 `narrow-dead`（收窄后不可达代码）。

三档严格度：默认（只查显式标注岛内）/ `--strict`（岛内推断传播）/
`--strict-all`（公开 API 必须标注）。baseline 棘轮复用。

### 4.5 缓存（增量地基，将来 LSP 复用）

每模块导出 `%(file-hash, signatures)` → `.typecache.json`
（进 .distignore，同 lint-baseline 模式）；hash 未变直接用缓存签名，
跨文件检查不重解析依赖。

### 4.6 验收：对拍测试（金标准）

静态判定「这行会炸」的用例，测试里**真的跑**那段代码对照运行时结果。
阳性（静态说错=运行时真错）与阴性（静态沉默=运行时无事）双向对拍。

## 5. 交接清单（新会话从这里续接）

- **仓库**：`C:\Users\Administrator\Reku`；分支 master；
  gitee 主仓已推（HEAD=`6ccd59b`），github 镜像 `zby83/reku` 未建（404，
  建好后 `git push github master`）
- **验证命令**：`C:/rakudo/bin/raku.exe -Ilib t/01-basic.rakutest`（15/15）；
  `C:/rakudo/bin/raku.exe -Iraku-pm/lib raku-pm/bin/raku-pm.raku check Reku`
  （在 `C:\Users\Administrator` 下跑，0 错误）
- **当前版本**：0.1.0（META6 已同步三模块 provides）
- **下一步**（按序）：
  1. Phase 0 探测：RakuAST 类型节点 API 实测
     （`Parameter.type` / `VarDeclaration` / `ApplyInfix` 类型提取面；
     格运算符静态可比性）——产出 API 对照笔记（raku-toolchain 技能
     有 Phase 0 惯例可参照）
  2. `Reku::Types` v1：Symbols + Types + Infer + `--reveal`
  3. 检查器五类 + 三档 + baseline
  4. fmt/lint 迁移（§3 要点）
  5. `reku check` 总入口 + CLI
- **相关技能**：`raku-toolchain`（四阶段路线图与 RakuAST API）、
  `raku-pm-project`（作者惯例）、`raku-windows`（Windows 陷阱）
- **已知坑速查**（全部实测在案）：`-e` 下 `$*PROGRAM` 是 `'-e'`；
  Raku 续行只认行尾运算符；`my int` 原生类型禁止 `:=`；
  `.=` 是 ApplyDottyInfix+CallAssign（写检测别漏）；Raku 签名不支持
  联合类型（`Int|Str $x` → Malformed，用 subset）；
  `Positional @a` 是元素类型约束（拒 Array/List）——sigil 即类型；
  RakuAST::Macro 不存在；Windows 下 raku print→stdout 有 CRLF 假象
  （取证走 Raku 侧比较）
