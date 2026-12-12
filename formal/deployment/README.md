# 部署、证据与激活

这里用独立的有限状态机检查脚本在什么条件下可以前进、失败后留下什么记录。所有链读数、文件系统、第三方源代码核验都用有限结果代替。本轮只运行了 TLC，没有运行原部署、激活或验收脚本。

## Robinhood 引擎

[EngineJournal.tla](EngineJournal.tla) 对应 [deploy-buyback-engine.ts](../../scripts/deploy-buyback-engine.ts) 的 main、broadcast 和 ensureModule。

| 命令或事件 | 前置条件和状态变化 |
|---|---|
| 默认或 `--verify-only` | 校验 4663、版本 2、构建、固定配置、依赖与已有合约。可以写预检和验证清单。缺失的模块不会被此模式部署。各阶段有提前返回或报错分支，模型用 stopped 或 failed 表达 |
| `--deploy` | 复核代码与构建摘要、分叉验收、依赖、部署身份及预算。bootstrap 只允许前六步，完整审查、真实 Automation 及非替身验收才允许最后一步。脚本依次处理 oracle、swapper、executor、assetOracle、vault、forwarder、engine |
| 新步骤 | 签名 → 先持久化 broadcasting、哈希、调用摘要及 nonce → 提交 → 等待两次确认 → 持久化 confirmed 或 reverted → 验证代码、绑定或事件 → 保存模块。Swapper 先记事件地址，再查克隆实现和参数，模型将两步合并 |
| 恢复步骤 | 已有地址直接复验。已有交易日志时查原交易和回执，检查发送者、nonce、目标、数据、零价值、确认数与区块身份。缺失、回退、身份不符均会停下。若日志写入成功而广播尚未发生，下一次可能一直查不到回执。模型不承诺自动恢复 |
| 写入失败 | 临时文件、同步、rename、目录同步。模型允许旧记录不变，或新记录已可见后停止。完成的前缀用 done 表示，同一步骤最多一次 Send 的结论只适用于单进程串行、日志未被删除或回滚 |

[EngineAcceptance.tla](EngineAcceptance.tla) 从模块就绪开始。依赖还未齐备时源脚本可先写 bootstrap 等待 Automation 初始化或最终审查。完整部署后写 deployed_runtime_verified，逐个检查源码。只有部署模式可提交源码，提交后最多轮询八次。全部匹配再写 deployed_verified。最终激活证明单独判断，RPC 失败时保留已有已核验记录。首次未完成可写 pending。独立的 `--record-activation` 只接受已验证部署并复读链上证据。

[record-engine-cutover.ts](../../scripts/record-engine-cutover.ts) 核对原激活的图指纹、区块与运行时上线时间。候选块至少到激活高度，时间不早于 not-before，且不高于 finalized。默认 dry_run，写入模式才保存，已记录则拒绝再次设置。模型将候选块分为五类，用 3 和 4 表示两个合格选择。检查清单只能从未记录转为一次有效记录。假设固定部署图和一个写入者，文件原子替换不等价于并发 compare-and-swap。

## NFT 工厂

[VaultDeployment.tla](VaultDeployment.tla) 对应 [deploy-nft-vault.ts](../../scripts/deploy-nft-vault.ts) 的 nodeKind、runPreflight、rehearse、runVerify、recordVerification。

- 未证实的 RPC 不能写正式或演练结果。回环或开发节点使用演练目标。已知主网端点还要匹配历史锚块。
- `--preflight` 校验 4663、尚未部署、离线重建、发送者、nonce、预计地址、依赖、余额和费用。通过才落未签名数据与 ready 报告。失败写专用报告，旧成功报告可能仍在。单独的 `--sourcify-input` 只导出编译输入。
- `--rehearse` 自建分叉，`--deploy-local` 可复用本机 Anvil。只允许在回环的 Robinhood 分叉上演练。随后检查创建回执、运行时代码与绑定，写临时清单和总结。显式提供的节点由提供方管理。脚本自建的分叉在 finally 停止，出现向上游写入的尝试则演练失败。
- `--verify` 用同类型预检报告或显式发送者与 nonce。要求成功的创建交易、两次确认、预测地址、创建字节码、工厂运行时、常量和衍生地址均匹配。结束前再次检查确认与区块，正式记录额外要求 finalized。已记录同一条时不改，冲突拒绝。先写证据，再写清单中 4663 的工厂条目。失败可留下只有证据的中间状态。模型区分两次完成的写入，未建模单个文件的部分字节写入、身份哈希碰撞和多进程覆盖。

## 验收脚本

[OperatorChecks.tla](OperatorChecks.tla) 只投影命令选择、核对、记录、清理与退出结果。检查本机演练的入口、单次显式 Base 激活写入前两轮检查、并发冲突、六阶段回执和清理完成条件。

| 实现 | 跳转与副作用 |
|---|---|
| [deploy-launch-guard.ts](../../scripts/deploy-launch-guard.ts) | 默认只核对 8453 或 4663 的依赖、代码与绑定。部署分支限定回环 HTTP、31337、Anvil、解锁测试账户，成功后再核对 Guard 字节码与不可变参数。可输出证据文件 |
| [deploy-base-collector.ts](../../scripts/deploy-base-collector.ts) | preflight 与 verify 均检查固定架构、最终区块、实现及 Automation 身份。仅在账户已核验且有部署者时计算未签名序列。verify 另查已部署 Collector，未要求激活。最后重读区块哈希。均无部署广播 |
| [verify-base.ts](../../scripts/verify-base.ts)、[base-activation-record.ts](../../server/base-activation-record.ts) | 常规启动核验可落本地记录。显式记录要求正式 Base 私有存储和已配 Collector。先查完整图，读期望值，在源和目的链两次核对身份、锚块、最终高度、至少 64 块深度和链头，再做 CAS。冲突不写。激活已写后报价或报告失败，不回滚记录。定价为可选步骤 |
| [verify-base-first-flow.ts](../../scripts/verify-base-first-flow.ts) | 人工指定 claim、release、baseTransfer、arrival、forward、execute 的哈希。核对两链最终区块、事件、净转账、链内顺序与末次检查点，独占新建报告。相等金额无法单独证明跨链资金来源 |
| [verify-robinhood.ts](../../scripts/verify-robinhood.ts)、[verify-asset-logos.ts](../../scripts/verify-asset-logos.ts)、[verify-deployment.ts](../../scripts/verify-deployment.ts) | 分别核对资产目录及只读模拟、图标格式与索引、发布标识及站点证据。模型只表示校验通过、输出与失败，详细发布流程另见运行时模型 |
| [verify-database.ts](../../scripts/verify-database.ts)、[verify-buyback-source-fork.ts](../../scripts/verify-buyback-source-fork.ts) | 前者使用隔离的 verify 和 restore 作用域写测试数据并在 finally 清理，后者在隔离节点核验并回滚快照、停止节点。模型检查整个命令成功时清理已完成。数据库报告可在清理前写出，单看报告不能证明完整退出成功 |

模型中记录位表示完成的指定写入。一次写入失败后底层实际是否落盘、第三方最终一致性、各合约部署是否已经发生、真实激活状态都不由这些搜索判断。
