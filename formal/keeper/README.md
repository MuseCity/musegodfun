# 双链回购任务与故障恢复

[合约身份](../../server/contract-identity.ts)、[Base 激活记录](../../server/base-activation-record.ts) 与 [Robinhood 激活核验](../../server/buyback-activation.ts) 决定哪些链上读数可信。身份记录的并发写入见 [AuditPages](../ledger/AuditPages.tla)，部署验收见 [部署](../deployment/README.md)。[Base](../../server/base-buyback.ts)、[Robinhood](../../server/buyback-engine.ts) 以及 [汇总](../../server/buyback.ts) 返回的状态可能来自缓存。汇总刷新失败可展示旧值。展示状态只提供候选输入，执行另有开关、身份和链上复验。

[Totals](Totals.tla) 单独检查 [回购汇总读取](../../server/buyback.ts#L323) 和 [stats 派生](../../server/app.ts#L335)。fork 拒绝读取，主网合并在途请求，在同一块核对六个计数器，要求总供应为正且销毁余额不大于总供应。失败时有旧样本则保留并标 stale，无样本则汇总不可用且 stats 报错。所有结果缓存 5 分钟，连续失败可能反复沿用旧值。模型只展开总供应和销毁余额 0–2，其他完整性合为一项。检验可用条件、错误分流和旧值保留，未限制旧样本最大年龄。

## 从命令到任务

| 入口 | 条件和变化 | 模型检查什么 |
|---|---|---|
| [Base 启动器](../../scripts/base-keeper-wrapper.mjs)、[进程锁](../../scripts/base-process-lease.ts)、[Robinhood 启动器](../../scripts/rh-keeper-wrapper.mjs) | Base 先跑一次受限审计并验证 `startup_verified`，再读配置、核对固定版本和执行开关。Robinhood 核对已批准版本。迁移日志须停用执行、锁定源和目标、封住源、复制日志和任务状态、同步后启用目标。运行中由各自的锁排除另一实例。 | [Operator](Operator.tla) 两次并发启动，Base 选审计路径，Robinhood 选一次迁移路径。检查持锁独占、部分复制不可启动。假定系统锁及文件同步符合预期，未模拟操作系统故障。 |
| [Robinhood 选任务](../../scripts/buyback-keeper.ts#L248)、[Base 调度](../../scripts/base-buyback-keeper.ts#L511) | Robinhood 按池同步未记账收入、收取有健康收入的池费。MUSEGOD 销毁，静态不支持的非 WETH 资产释放，符合条件的 WETH 转发，其他可定价资产转换。另查来源账户授权与金库执行机会。Base 依次优先处理 release、release_untracked、claim、sync_untracked。候选去重、模拟、复核执行条件，失败可跳过或停止。 | [Selection](Selection.tla) 一个池和一种资产，枚举通过前置筛选的候选子集。检查审计模式无提交、Base 顺序、执行前收益复核和单轮不重试。利润、冷却、余额与可用额度抽象为筛选结果，未展开每次试探数量或跨资产争用。 |
| [重试策略](../../scripts/keeper-task-policy.ts)、[余额提醒](../../scripts/keeper-balance-alerts.ts) | 同任务回退后由 2 分钟指数退避至 1 小时。1 小时内 3 次回退或 24 小时失败费用达到 0.001 ETH 时暂停后续尝试。单次预留上限 0.002 ETH。低余额、长期停滞可触发提醒，提醒不更改执行许可。 | [TaskPolicy](TaskPolicy.tla) 费用单位 0.0005 ETH，假设实耗不超过预留，时间按窗口成组到期。检查次数、告警状态和失败费用严格小于两上限之和。停止阈值允许最后一次消耗跨过阈值。 |
| [转换预览](../../server/buyback-engine.ts) | 取可用余额与 300 秒窗口剩余额度，核实 Kyber 路径、参考值和模拟。预览本身不签名。其他调用可在实际执行前消耗额度。 | [Conversion](Conversion.tla) 一个窗口，初始 20 单位、上限 2，参考值 99–101，最低返回按 99% 向上取整。检查守恒、输出下限和预览无支出。跨窗口预算另见 [RollingBudget](../contracts/RollingBudget.tla)。 |

## 签名以后

| 路径 | 中断、重启和复核 | 模型边界 |
|---|---|---|
| [Base 提交](../../scripts/base-buyback-keeper.ts#L126) 与 [批次核对](../../scripts/base-buyback-keeper.ts#L215) | 先在本地和公开账本写 unknown，再做最后检查及广播。确认未发出时要核对放弃标记，无法判定则停在未定状态。重启核对哈希、同 nonce 替换或取消、回执、区块和实际费用。证据缺失及单资产失败单独隔离，区块失效需回到不确定状态。最终性另行复核。 | [BaseJournal](BaseJournal.tla) 一笔交易，允许两次持久化之间中断。检查先记再发、放弃未发交易的条件、证据缺失时 nonce 已消耗及最终态。 |
| [Robinhood 提交与恢复](../../scripts/buyback-keeper.ts#L105) | 先持久化已签交易的公开元数据，再广播。广播结果不明时停止后续任务。恢复时按保存的哈希和 nonce 核对回执与确认数，再登记失败成本、更新日志。 | [RobinhoodJournal](RobinhoodJournal.tla) 一个任务、两个 nonce，检查日志先于广播、前一笔未决不得继续、失败成本先入账。无法保证仅有哈希的未广播交易最终完成。 |
| [历史跨链批次](../../server/buyback-batches.ts) | 新建入口已停用。保留历史授权、入金、同 nonce 替换及取消、未找到或过期、跨链在途、退款、目的链到账和销毁恢复。核对目的链、实际净额和销毁证据，重组后重新计算指标。 | [RelayRecovery](RelayRecovery.tla) 一份旧批次、一个计量单位。检查退款不可作为销毁，销毁须有来源、到账和销毁证据且不超过到账。未连接跨链提供商。 |

以上模型以回执、余额、账户、签名验证和发布版本检查的结果作为环境输入。外部返回值的真实性、主网实际成交及 keeper 常驻进程的可靠性均不在本次验证内。
