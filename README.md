# Reku

**Raku 语言的静态工具集**——解析、检查、格式化、渐进类型检查。
渐进式路线：100% 保留原生语法，不碰语言核心，只补工具。

**当前版本：1.6.0**（以 `META6.json` 为唯一事实来源）

    raku-pm install Reku

## 现有模块

| 模块 | 功能 | 状态 |
|---|---|---|
| `Reku::SourceFiles` | 源文件发现（lib/bin/t/tools/xt + 根散落，统一口径） | ✅ |
| `Reku::Parse` | 文本 → RakuAST（含同进程重复解析不撞包的 forget 机制、origin/字面量/注释/行列定位） | ✅ |
| `Reku::Types` | 渐进类型检查 v1：符号表 + 类型格 + 字面量推断 + `reveal`（赋值兼容检查，宁漏勿误） | ✅ v0.2.0 |
| `Reku::Check` | 检查器：Diag 错误码 + E-ASSIGN/E-RET/E-ARG 三检查点 + 三档严格度 | ✅ v0.3.0 |
| `Reku::Check::Baseline` | 基线棘轮（指纹=错误码+行内容；存量豁免只拦新增） | ✅ v0.3.0 |
| `Reku::Stubs` | 依赖模块公开 API 签名提取 + typecache（hash 未变免解析） | ✅ v0.4.0 |
| `Reku::Lint` | 四规则静态检查（子进程波次 + baseline + --staged） | ✅ v0.5.0 |
| `Reku::Fmt` | 格式化（七规则 + 保真双检；--check/--write/staged） | ✅ v0.5.0 |
| `Reku::Reach` | 静态可达集清单（入口 → use/require 闭包 + confidence + compile_time_effects；Precache M6 接入） | ✅ v1.4.0 |
| `reku` CLI | `check/fmt/lint/types/reach/files` 总入口（bin/reku.raku；关键子命令支持 `--json` 契约） | ✅ v1.6.0 |
| `tools/corpus-regress.raku` | 全语料零误报回归（raku-pm + Duckula，types 双档 + 可选 lint，`--json` 报告） | ✅ v0.6.0 |
| `tools/corpus-check-fork.raku` | fork 版真实语料审计（每文件一子进程，G2 假绿修复后的口径） | ✅ v1.0.0 |
| `tools/corpus-fmt-idempotent.raku` | fmt 幂等性回归（第二遍 changed=False） | ✅ v1.0.0 |
| `tools/install-hooks.raku` | 预提交钩子安装（`reku lint --staged`；`--remove` 卸载） | ✅ v0.6.0 |

## 路线图（对齐 mypy 的 Raku 版）

| 命令 | 功能 | 来源 |
|---|---|---|
| `reku fmt` | 格式化（七规则 + DEPARSE 等值 + 语义指纹双检） | raku-pm fmt 1.7.0–1.9.0 迁移 |
| `reku lint` | 静态检查（四规则 + baseline 棘轮） | raku-pm lint 1.3.0–1.8.0 迁移 |
| `reku types` | **渐进类型检查**：类型格 / 局部推断 / 五检查点（assign、arg-type、return-type、no-method、multi-no-match）/ 三档严格度 / 依赖 API stub 提取 / 「静态说错 ⟺ 运行时真错」对拍测试 | 新能力（本项目主菜） |
| `reku check` | 轻量总入口（lint + types 默认档） | 新 |

命名说明：`App::rak` 已是 lizmat 的 Raku 代码搜索工具，故另名 **Reku**（生态无撞名）。

## Usage

    use Reku::Parse;
    my $p = Reku::Parse::parse($source, :name($file.basename));
    $p.ast;          # RakuAST::CompUnit
    $p.text-of($n);  # 节点原文
    $p.line-of($pos); # 0 基行号

    use Reku::Types;
    Reku::Types::reveal($source);   # 类型岛 reveal 行列表（无注解 → 无警告）
    Reku::Types::infer($source).symbols;  # 本文件符号表（变量/例程/subset）

## 设计原则

- **宁可漏报，绝不冤枉动态惯用法**（误报会杀死渐进工具的信任）
- 解析不执行顶层代码（与 `raku -c` 同语义）；BEGIN 会跑
- 每文件一个子进程 + 波次并行（RakuAST 同进程重复解析会撞包声明）
- 子集静态化的基线棘轮：存量豁免、只拦新增

## 平台功能（v1.2.0）

- **抑制注释**：行尾或独占一行写 `# reku: ignore`（可选
  `[E-ASSIGN, prefer-bind]` 只抑制列出的错误码/规则名；独占一行时抑制下一行）
- **severity 分级**：`error`（E-* / parse-error）> `warning`（W-STRICT /
  unused-use / missing-type / bind-then-write）> `info`（prefer-bind）；
  CLI `--severity=error|warning|info` 设最低显示级别（默认 info）
- **配置文件** `.reku.json`（项目根；CLI 旗标覆盖）：
  `severity`、`types.level`（default/strict/strict-all）、`types.cache`、
  `lint.baseline`、`fmt.indent`、`fmt.width`
- **增量缓存**：`reku types` 默认按「文件哈希 + 档位 + 版本」复用上次结果
  （`--no-cache` 绕过），缓存文件 `<项目根>/.reku-cache.json`

## 泛型 v1（v1.3.0）

- 参数化类型解析：`Array[Int]` / `Hash[Str, Int]` / `Box[Int]`
  （`RakuAST::Type::Parameterized`）→ T 带泛型实参；`Array[Str].new` 推断
- 泛型实参兼容（不变式）：`Array[Int]` 不满足 `Array[Str]`；任一侧无实参 →
  放行（宁漏勿误）
- 容器元素检查：`.push/.append/.unshift/.prepend` 实参与 `$a[0] = …` 写入
  比元素类型（`my Int @a; @a.push("s")` → E-ARG）
