# MUSEGOD 隐式状态机与 TLA+ 验证

2026-12-12 对业务代码 `ea6824b` 的初次审查找到八条反例。本目录记录修复后的行为。**七项仍适用的性质已并入常规检查，两个历史账本的写入入口已移除。** 本地 TLC 对 62 个有限模型完成搜索，未发现违反已配置性质的路径。

[指令索引](commands.md) 列出 `createApp` 的全部 51 个显式 HTTP 方法与路径组合，并列出钱包、定时任务、合约、数据库和脚本入口。各领域说明把命令、条件和持久化效果对应到 TLA+ 动作。

## 八条反例如何回归

| 原先会触发异常的顺序 | 修复后检查的行为 | 性质与回归测试 |
|---|---|---|
| 同一计划有两个哈希，A 确认后重组，B 成为有效交易，后台先复核 | 证实旧块失效后，撤销 A 的同时把被替换的同计划候选重新排入队列并清退避 | [CanonicalReplacementTracked](launch/LaunchQueue.tla) · [发行服务](../tests/launch-service.test.ts) |
| 同样的重组，清理 A 之前客户端直接登记 B | 先核实旧区块与新回执，按原锚点撤销旧确认。新目录、区块锚点和队列确认原子提交，失败时可重试 | [ConfirmedHasMatchingToken](launch/LaunchQueue.tla) · [数据库事务](../tests/fixtures/launch-reorg.sql) · [NFT 并发](../tests/nft-register.test.ts) |
| 两个标签页各自追加不同交易 | 按网络和交易哈希分键，写入一笔不覆盖另一笔。保留未决记录及最新 200 笔已结算记录，不迁移旧整表 | [NoLostPending](client/ClientHistory.tla) · [交易历史](../tests/transaction-history-network.test.ts) |
| 两次保存资料均已提交，新响应丢失，旧响应才返回 | 旧响应不得填回已失效缓存。无法确定最新值时，下次读取回源 | [NoStaleCacheAfterReplies](community/Profile.tla) · [资料](../tests/token-profile.test.ts) |
| 预览结束时最后一次续租还在进行，随后失败 | 等在途续租结束再决定结果，丢失租约返回 429 | [NoSuccessAfterFailedRenewal](runtime/PreviewLease.tla) · [预览](../tests/runtime-safety.test.ts) |
| 上线核验失败，读到候选版本后外部发布者切换版本 | 失败处理只读检查和报告，绝不再次部署。记录上个版本与观测到的版本，必要时人工处置 | [NoExternalRollbackOverwrite](runtime/Release.tla) · [发布](../tests/release-policy.test.ts) |
| 共享同一次资产探测，网络检查失败 | 所有调用都拿到相同的未验证列表，只累计一次失败 | [SameProbeResult](runtime/AssetProbe.tla) · [资产探测](../tests/review-regressions.test.ts) |
| 历史 Vault、Custody 提交允许回退游标却留下更高的事件 | 两套旧 RPC 停用，历史表不进入新备份和恢复。保留当前分页及审计 | [退役 SQL](../supabase/migrations/20261212000000_retire_buyback_ledgers.sql) · [数据库](../tests/runtime-database.test.ts) |

**部署边界**　已有数据库需按顺序应用退役 SQL 和[发行登记 SQL](../supabase/migrations/20261212010000_launch_reorg.sql)。发行 RPC 切换到五个参数，须停旧版登记和复核写入，切换数据库与服务后再恢复。回退时一并恢复对应版本的 RPC 和服务。失败的候选 Worker 可能仍在提供服务，按[运行说明](../README.md)核实当前版本与签名开关。模型与测试不会自动更改已部署环境。

## 模型范围和本轮结果

| 领域与源码对照 | 主要指令或事件 | 模型数 | 各模型不同状态数之和 |
|---|---|---:|---:|
| [浏览器](client/README.md) | 路由、钱包会话、编辑、授权、签名、交易恢复、行情订阅 | 15 | 7,256 |
| [发行](launch/README.md) | 准备、模拟、首购、锁仓、NFT 占用与结算、登记、重组和钱包同步 | 9 | 6,577 |
| [社区](community/README.md) | 资料、帖子、密钥、重放和媒体上传 | 3 | 3,366 |
| [行情](market/README.md) | 报价、快照回退、订阅更新、乱序成交、重新入块和剪枝 | 5 | 3,045 |
| [运行时](runtime/README.md) | 分派、准入、队列、租约、资产验证、暂停、定时维护、恢复、发布和故障处理 | 9 | 184,779 |
| [回购执行](keeper/README.md) | 审计、交接、选任务、预算、双链交易日志、重启、汇总和历史批次 | 8 | 13,139 |
| [合约](contracts/README.md) | 发行保护、归集、费用、价格源、滚动预算、闪兑和结算 | 8 | 157,486 |
| [账本](ledger/README.md) | 比较并写入、批次分页 | 1 | 7,148 |
| [部署](deployment/README.md) | 部署、续跑、验收、证据、切换和激活 | 4 | 2,201 |
| **合计** | **62 个常规配置均完成搜索** | **62** | **384,997** |

常规配置引用 174 项状态不变量、36 项时序性质，含各模型的类型约束。TLC 共生成 3,263,740 个状态，各次搜索结束时队列均为空。上表为各自独立搜索的统计之和，未合并为一个全局搜索空间。另用 TLC 的 `-coverage 60` 复查，去除 Init 后报告的 426 个动作计数条目均产生过后继。这些条目可能合并分支或按调用位置拆分，不能当作源码分支覆盖率。

## 如何读模型

每份 `.tla` 用 `Init` 描述初态，`Next` 枚举一步能发生的动作。动作中的条件决定能否执行，带撇号的变量是下一状态的值，`UNCHANGED` 指定保持不变的字段。配置用 `INIT / NEXT` 或 `SPECIFICATION Spec` 选择行为。状态不变量要求每个可达状态都成立，时序性质可限制相邻两步或整条执行路径。

例如 [LaunchQueue](launch/LaunchQueue.tla) 允许跟踪、观察回执、登记、回退、最终确认、延迟及重试。`SingleConfirmation` 只要求至多一个确认哈希。`ConfirmedHasMatchingToken` 进一步要求队列确认的哈希与目录一致。`DisplacedWake` 检查移除旧登记这一步必须同时唤醒被替换的候选交易。三项在同一次搜索中检查。

模型缩小账户、金额、时间、并发者和区块数量，合并部分内部步骤。拒绝、等待或终止有时表达为原地不变。保留 TLC 死锁检查，有显式停留的状态仍可能长期没有进展。只有部分模型在列明的公平性和环境假设下检查最终进展，例如 [钱包与登记交接](launch/Handoff.tla)。每个领域的说明列出具体边界。TLC 穷举的是这些有限抽象的可达状态，未验证它们与每行实现等价，也未对所有子系统的笛卡尔积、任意网络行为、密码学或生产链做全局证明。

## 本地复核

以下从仓库根目录执行。本轮使用 Java 21、TLC 2.19（tla2tools.jar v1.7.4）和项目现有 Node 24 依赖。将环境变量设为本机实际路径。Java 已在 PATH 时可省略第二行。

```sh
export TLC_JAR=/absolute/path/to/tla2tools.jar
export TLC_JAVA_BIN=/absolute/path/to/java
formal/check.sh
```

[检查脚本](check.sh) 为每个配置创建临时目录，逐个运行 TLC 广度优先搜索。发现反例、死锁、未清空队列或运行异常都会使脚本失败。项目的 `npm test` 包含上表中的业务回归，`npm run build` 包含两套 TypeScript 检查。

[运行时数据库测试](../tests/runtime-database.test.ts) 使用指定的本地 Docker 镜像，[帖子数据库测试](../tests/token-post-store-postgres.test.ts) 需显式开启。缺少对应条件时测试框架会标为跳过。本次另在隔离的 PostgreSQL 18.6 用私有 Unix 套接字替代容器连接，执行两组集成断言，另核对从旧版八个 SQL 文件安装后应用两份新 SQL 的效果。钱包、RPC 和发布平台使用测试替身，未进行主网交易或实际发布。

## 从源码复查遗漏

```sh
node formal/inventory.mjs > formal/branches.md
```

[索引生成器](inventory.mjs) 从当前工作区的 Git 跟踪路径读取 `src`、`server`、`worker` 和 `scripts` 中 181 个 TS、TSX、MJS 文件，排除声明和 test- 脚本。另读 `contracts/src` 的 11 个 Solidity 文件和 8 个 SQL 迁移。用 TypeScript AST 提取条件、异步边界、事件、赋值及潜在写入，Solidity 和 SQL 按行匹配。本次 200 个文件产生 26,149 条语法线索，含嵌套和可能的误判。纯读取、未单独建模的分支、第三方实现和测试夹具不计入验证结论。生成的大索引无需纳入版本库。
