# Reku vs 同类项目对比 + v2 重构技术选型

> 2026-12-15。基准为当日实测（Duckula 109 文件 / Reku 自库 32 文件，
> Windows，Rakudo Star 2026.11）。对标：mypy、ty（Astral）、pyrefly（Meta）。

## 一、量级差距（诚实数据）

| 维度 | Reku（实测） | mypy | ty (Astral) | pyrefly (Meta) |
|------|------|------|-----|---------|
| 实现语言 | Raku（解释型，MoarVM JIT 有限） | Python | Rust | Rust |
| 吞吐 | **~1.3 文件/秒**（109 文件 86s） | 慢（大库分钟级） | **~10⁶ 行/秒** | **~1.8×10⁶ 行/秒** |
| 109 文件耗时 | 86s（types fork v2） | ~5–15s | **<1s** | **<1s** |
| 增量/缓存 | typecache（stub 层签名） | 缓存模式 | **Salsa 细粒度增量** | 增量 + LSP 常驻 |
| LSP | 无（Phase 5 远期） | 有 | 有 | 有 |
| IDE | 无 | 有 | 有（VS Code） | 有（导航/补全/高亮） |
| 团队 | 个人 | 社区 + Dropbox 遗产 | Astral 全职 | Meta 全职 |

**性能差 3–4 个数量级**——但注意：86s 主要由 fork 架构的每文件 raku
启动开销（~0.7s/进程）主导，不是检查逻辑本身慢。单文件检查约 0.5–2s
（含 parse）。

## 二、架构欠缺（按影响排序）

**1. 无增量分析引擎（最核心差距）**
ty 的 Salsa / pyrefly 的增量模型本质是**查询缓存**：文件哈希不变 →
直接复用上一轮结果。Reku 的 typecache 只覆盖 stub 层签名，**诊断层
零缓存**——每次全量重算。这是 86s vs <1s 的根本原因，比语言慢更致命
（语言快慢是常数因子，增量是复杂度因子）。

**2. fork 隔离是架构补丁，不是架构优势**
每文件一子进程是为了绕 RakuAST 编译的进程级全局状态污染（导出注册表、
GLOBAL stash——Duckula 实测同进程多文件互 use 卡死）。同类项目用
不可变快照 + 查询式架构天然隔离，不需要进程隔离。这个补丁还杀死了
共享缓存的可能性（每个子进程重新 parse 所有依赖）。

**3. 类型推断深度浅一档**
mypy/ty/pyrefly 做跨文件全程序流敏感推断；Reku 是「显式标注岛 +
局部推断」（渐进契约，设计选择而非缺陷，但差距所在）：
- 无流敏感分析（if/else 分支收窄）
- 无泛型参数解析（`Array[Int]` 当不透明名）
- 无协议/duck 声明匹配

**4. LSP 缺位**
edit-loop 反馈 = 保存 → 等 86s → 看结果，同类是保存即红/绿下划线。
ROADMAP Phase 5 列远期的结构性原因：没有增量引擎，LSP 每次编辑全量
重算 = 不可用。

**5. 生态单薄（可比性有限）**
ty/pyrefly 有 Meta/Astral 全职团队 + monorepo 级实战；Reku 是个人工具
+ Raku 小生态（本身是取舍的一部分）。

## 三、功能面盘点

✅ 已有：五检查点（assign/ret/arg/strict-all/no-method）、三档严格度、
baseline 棘轮（Raku 侧 + lint 侧）、fmt、lint 四规则、zef 发布、
`--version`、pre-commit 三步门禁（版本一致 → lint --staged → fmt --staged
--check --lenient）。

❌ 同类标配而缺（与语言无关的平台功能）：
- **错误抑制注释**（mypy 的 `# type: ignore` 同款 `# reku: ignore`）
- **配置文件**（pyproject.toml 同款——现在全靠 CLI 旗标）
- **规则分级 severity**（error/warn/info 三级 + CLI 过滤——现在 E-*/W-*
  有语义但无分级过滤）
- **编辑器集成 / watch 模式**

❌ 高阶（推断能力类）：
- 泛型参数解析、流敏感收窄、协议匹配、import 解析深度、per-file-ignores

## 四、务实的结论

1. **Reku 定位 = Raku 生态的 mypy 极简版**——五检查点 + 门禁纪律已在
   自家和两个真实语料验证零误报（E-METHOD 4218→1），地基扎实。
2. **下一个最大杠杆不是换语言，是增量缓存**：文件哈希 → 结果缓存 →
   只查变更文件（fork 架构兼容——缓存层放父进程，结果按「文件哈希 +
   Reku 版本 + 档位」键控）。预计 86s → 冷 ~20s、温 <2s，量级 ≈ mypy，
   对个人工具够用。
3. **换语言是二期决策**：等 Raku 生态用出价值（或 RakuAST 6.e 解除
   already-exported 限制）再评估，届时重写的是**成熟规则的移植**，
   不是从零再来。

---

# v2 重构技术选型（Go / Rust / Zig / Nim）

## 硬约束

- 必须吃 Raku 语法（parser 是第一道关、最大成本项）
- 跨 Windows/Linux、产物单一二进制
- 长期可维护（个人项目，工具迭代频繁，编译-调试循环要快）

## 候选对比

| 维度 | Go | Rust | Zig | Nim |
|------|----|------|-----|-----|
| Raku 语法解析器 | ❌ 自写 | ❌（tree-sitter-raku 社区语法可参考） | ❌ 自写 | ❌ 自写 |
| 开发效率 | ⭐⭐⭐⭐⭐ | ⭐⭐（借用检查拖原型） | ⭐⭐⭐ | ⭐⭐⭐⭐ |
| 并发模型 | goroutine（波次并行天然契合） | 优秀但复杂 | 一般 | ARC/线程池够用 |
| Windows 体验 | ⭐⭐⭐⭐⭐ 官方一等 | ⭐⭐⭐⭐ | ⭐⭐⭐ | ⭐⭐⭐ |
| 单二进制 | ✅ | ✅ | ✅ | ✅ |
| 编译速度 | 秒级 | 分钟级 | 秒级 | 秒级 |
| 性能天花板 | 高（GC 但极快） | **最高** | 最高 | 高 |
| LSP 底座 | golang.org/x/tools 现成 | tower-lsp 等 | 无成熟 | 弱 |
| 长期维护风险 | 最低 | 低 | 中（1.0 前 API 不稳） | 低-中（社区小） |
| 同构标杆 | gopls | rust-analyzer / ty / pyrefly | — | — |

## 推荐排序

**1. Go（推荐）**
- gopls 是「静态检查器 + LSP」的同构标杆，架构可直接借鉴（packages
  驱动 + 查询缓存）
- 自写 Raku parser 是最大成本项，Go 的秒级编译 + 无借用心智让频繁
  调整最可承受
- 波次并行、缓存、LSP 底座全是标准库/官方生态
- 分发习惯与 raku-pm/Reku 一致（单二进制 + Windows 一等）

**2. Rust**
- 性能天花板最高；ty/pyrefly 同款；若 v2 目标含「对齐 ty 的增量引擎」，
  现成 salsa crate 是它唯一压过 Go 的点
- 但 parser 原型期借用检查器会显著拖慢迭代

**3. Nim**
- 语法最像 Raku 的替代品（宏、渐进类型），学习成本最低
- 社区小、LSP 底座弱、协作生态几乎不存在

**4. Zig**
- 1.0 前语言不稳定（breaking change 频繁），适合精修性能，不适合
  长期工具项目

## 建议路线

1. **近期（Raku 内）**：
   - 增量缓存层（父进程哈希缓存 + 文件级复用）——吃掉最大痛点
   - 平台功能三件套：`# reku: ignore`、配置文件、severity 分级
2. **中期（v2，触发条件驱动）**：
   - 选 Go；第一步不是搬检查器，是**把 Raku parser 立起来**
     （tree-sitter-raku 语法作起点）——parser 稳了再逐条移植规则
   - Reku 的规则语义（宁漏勿误 + baseline 棘轮 + 错误码体系）是
     现成资产，移植是翻译不是重设计
3. **触发条件**：Raku 版增量缓存完成后若温启动 <2s 已满足 edit-loop，
   v2 紧迫性大降——**重构换来的 10⁶ 行/秒对个人工具 + 小生态是过度
   工程**；到 Raku 生态真有 monorepo 级用户（或 LSP 需求被反复提出）
   再启动。
