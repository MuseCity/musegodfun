# 发行、首购与 NFT 登记

这九个模型分开检查同一条业务链。入口见 [server/app.ts](../../server/app.ts)，核心流程见 [LaunchpadService](../../server/service.ts)。各模块的同名配置包含日常回归需要保持的性质。

## 链重组后，替换交易如何恢复

[LaunchQueue](LaunchQueue.tla) 只考虑同一网络、同一个已保存的计划、同一发行地址和两个竞争同一发送者 nonce 的交易哈希 A、B。两笔交易的创建参数和池相同。A 曾达到两次确认，尚未最终确定。链重组后 A 的区块失效，B 成为有效交易并达到两次确认。以下两条原先失败的性质已并入 [常规配置](LaunchQueue.cfg)。

| 交错顺序 | 检查性质 | 恢复结果 |
|---|---|---|
| 先跟踪 A 和 B，确认 A。重组后先运行后台 reconcile | `CanonicalReplacementTracked`、`DisplacedWake` | 证实旧块失效后，同一事务移除 A 的目录记录、重置 A、唤醒被替换的 B 并清除退避。即使暂时查不到 A 的回执，下一轮也可以处理 B |
| 确认 A，重组后在后台复核之前直接 register(B) | `ConfirmedHasMatchingToken`、`CatalogIsAnchored` | 再次核对 A 和 B 的主链区块，证实 A 失效后才解除旧确认。B 的目录写入、区块锚点、队列确认和替换同计划待定交易一起提交。只返回实际存储的 B |

登记和复核都先读目录和区块证据。客户端直接替换还要核对计划、发起人、交易和池。即使两笔回执同高，读到旧记录后也要再次查主链。节点落后、缺少旧块哈希、与同高 finalized 结果相互矛盾、计划不符或已最终确定，均不撤销旧确认。解除确认与新登记是两个事务，允许在两者之间中断。此时旧块已经证实失效，候选交易可以重试。新登记写入中断则目录和确认一起回滚。来源提升与 NFT 复核按交易和区块比对，防止同哈希交易重新上链后被迟到的写入覆盖。

- [SQLite](../../server/store.ts) 在写事务中复查状态和原区块哈希。[Supabase](../../server/supabase-store.ts) 通过 [musegod_mark_launch](../../supabase/migrations/20261212010000_launch_reorg.sql) 在同一网络和计划内串行化登记与重置。只有同计划的待定行会转为 replaced，已失败行和其他网络、计划的行不动。后台最终确认只接受本次核查过的区块哈希。
- **上线边界**。新 RPC 使用五个参数，旧的四参数入口已移除。部署时先停止旧服务的登记、复核写入，按序应用数据库脚本，再切换服务并恢复写入。回退要同时恢复相应版本的服务和数据库函数。脚本没有改写历史目录，也不会推测旧数据中缺失的区块证据。
- **模型边界**。模型把同一高度旧块被证实失效、RPC 不确定、有效新回执与已证实回退分开表示。延期是一位状态，最终确定假设不可逆。事务是单个动作，未逐条模拟 SQL 隔离、缓存或 RPC 在异步读取之间切换的每种情形。两条性质检查当前可处理性和一致性，不能保证外部节点最终恢复。

### 离线回归

在项目根目录运行 `node --import tsx --test tests/launch-service.test.ts tests/nft-register.test.ts`。[发行测试](../../tests/launch-service.test.ts) 的 `replacementFixture` 用临时 SQLite、真实的 `trackLaunch`、`register` 和 `reconcile`，替换 RPC 和 SDK 池状态。两笔交易分别使用不同哈希和区块哈希。先将 B 退避 300 秒，登记高度 10 的 A，再让同高度返回 B 的区块，A 的回执不可用。两种执行顺序都核对目录指向 B、A 被替换、B 已确认，且最终确定后不会被迟到的旧请求撤销。另测不同高度、同高迟到请求、写后中断、冲突计划和矛盾的最终性证据。[NFT 测试](../../tests/nft-register.test.ts) 检查同哈希重新上链后的旧来源和 NFT 写入。

[数据库测试](../../tests/runtime-database.test.ts) 在隔离 PostgreSQL 中执行 [事务用例](../../tests/fixtures/launch-reorg.sql)，覆盖权限、按网络和计划隔离、写入后回滚、旧锚点、唤醒和最终确定。Supabase 请求参数由替身检查。上述验证均不依赖真实链交易或线上数据库。

## 命令与状态映射

下表中的路径省略链前缀。模型只表示关键分支，未通过的纯输入检查保持原存储状态。各模型间的输入输出由表中前提衔接。

[Handoff](Handoff.tla) 另将钱包请求、未知结果、找回哈希、跟踪、上链、原子登记和通知钱包放在一张图内。暂停只阻止新签名。[ClientLaunch](../client/ClientLaunch.tla) 负责提交前条件。这里固定一份合法普通预览和一笔不可重组的交易，允许在登记中断后从保留的存储继续。假设最终服务可用且持续可执行的处理和刷新不会永远挨饿，检查已跟踪且稳定确认的交易最终在客户端显示已登记。它不保证未知哈希最终被找回，也不适用于前述多哈希重组场景。

| 入口与源码 | 条件与变化 | 模型与边界 |
|---|---|---|
| [opening-price.ts](../../server/opening-price.ts) 的 readOpeningValuation、[opening-valuation.ts](../../src/lib/opening-valuation.ts) | 验链和资产 → Base 取 WETH 参考 → 买入 → 用买到的数量反向卖出 → Base 复查参考 → 复核区块、时效和报价 → 提示。Base 从 10 单位开始，仅明确无路由时用 100 重试一次。4663 从 100 或等值原生币起步。点差或参考源异常可提示，身份不符、超时、结构错误拒绝 | [OpeningPrice](OpeningPrice.tla) 用四个 15 秒区间表示 60 秒。参考临近过期可重取，不能更新已有买卖两腿的时钟。ready 表示可用于定稿。价格数值、休市日历、参考源读取与 10 秒请求缓存按结果归类 |
| GET /first-buy/prices，POST /first-buy/quote、/first-buy/verify · [lifi.ts](../../server/lifi.ts) 和 [first-buy-payment.ts](../../src/lib/first-buy-payment.ts) | 参考价允许部分为空。预检配对、网络、账户、Guard 后，ETH→WETH 直接包装，其余走同链 LI.FI，只有代币输入需要授权。报价 60 秒。无回执或仅一次确认 pending，哈希、调用或区块不一致视为未知，确认回退为 reverted。包装核对代码与唯一 Deposit，兑换核对唯一完成事件、净到账和下限。恢复可验过期报价，prepare 会再核对账户、配对与实际到账数 | [FirstBuy](FirstBuy.tla) 枚举三种路径、六种回执、1 到 3 个单位的输出与净转账。输入固定 3，交换下限 2。代码身份、白名单及日志唯一性折叠为证据类别。恢复成功仅表示可继续准备 |
| POST /launch/prepare、/validate、/simulate · service.prepare、validateLaunch、simulateLaunch 和 [launch-plan.ts](../../src/lib/launch-plan.ts) | 配置、曲线、资产、直接发送账户、NFT 规则、费率及保护器合格才存预览。普通、首购、锁仓首购分流。刷新要匹配原发起人、意图、配对、费率、NFT、收费交易、购买和锁仓参数。新最低取本次滑点下限与已接受下限中的较大值。低于下限须人工按上次报价重确认。v2 定稿后签名有效 300 秒，旧版按价格时效。模拟前后复验，首购还需余额、授权和输出。仅真实签名前检查保护计划，恢复副本禁止签名 | [LaunchPlan](LaunchPlan.tla) 固定一个意图，模拟 100、110、120 输出和 1% 滑点，含两次模拟检查之间暂停或到期。不同预览各自保留，模型跟踪当前选择的那份。检查 `NoSilentReduction`，不把有利行情自动变成新承诺。资格检查按一次决策取样，未细分每次 await |
| GET /first-buy-lock/:address · [first-buy-lock-status.ts](../../server/first-buy-lock-status.ts)、[launch-verification.ts](../../server/launch-verification.ts) | 登记时核对 Guard、Bundler、唯一锁仓事件和净托管额。读取时同区块取 Bundler 代码、仓位及可领量。空仓返回空，异常身份及数量拒绝，30/90/365 天且 cliff 等于总期、指定接收人控制的仓位可显示。正可领取量才返回 claim 调用，目录缺失或错误只影响 recordVerified | [FirstBuyLock](FirstBuyLock.tla) 固定托管 3、保护下限 2，枚举已领与可领 0 至 4。对链上返回做边界检查。服务端不代替 Bundler 决定解锁时间 |
| POST /launch/register · service.registerOnce、[launch-policy-registry.ts](../../server/launch-policy-registry.ts)、[plan-attestation.ts](../../server/plan-attestation.ts) | 原始已存预览优先，其次请求备份、已存恢复副本。精确外层交易和唯一 Create → 备份另查可信费率、切换区块、重编码、价格锚和 Guard → 执行事件 → 池、区块、供应、费率和锁仓 → 保存与确认。旧 treasury 路由按链及清单切换时间加 360 秒的排他上限或适用区块界限判断。可信原始预览或有效当前/历史 MAC 才验证开盘价来源。借用同 calldata 的不同 NFT 发起人不能覆盖原计划或加入原计划队列 | [LaunchEvidence](LaunchEvidence.tla) 分开表示计划保存、保护、入队、目录与确认一起提交、来源升级和阶段中断。原始预览在池核查前入队，备份在验证后入队。签名暂停与历史注册相互独立。按阶段归并信任校验，未验证密码学、ABI、真实区块和缓存键正确性。来源单调性只在同一条记录存续期间成立 |
| POST /launch/track、/launch/register、service.reconcile | track 验交易与计划，按哈希幂等入队，入口见 100 条 pending 则拒绝。注册要求成功且至少两次确认。后台按到期次序最多 100 条，用游标轮转。未确定错误指数退避 5 到 300 秒，确认后一般 60 秒重查，无法取 finality 且记录满一天改为每小时。仅节点 finalized 才退出复核。确认回退删除目录并标记 failed，区块失效回到 pending | [LaunchQueue](LaunchQueue.tla) 建模同计划两哈希、无回执、成功、回退、替换、延后、重试、最终确定。延后压为一位，假设最终确定不可逆。UndoOrphan 和 Register 分别建模解除旧确认和登记新回执的事务，允许在两者之间观察新状态 |
| validate(signing)、track、register、reconcile · service.claimNftLaunch 与 [NFT 迁移](../../supabase/migrations/20261014120000_nft_single_use_indexes.sql) | 真实签名前将 NFT 与可选收费哈希一起锁 5 分钟。原计划可续期，同血缘刷新仅接管未提交的锁。复查名额和费用失败只释放未提交锁。已发送续至 10 分钟，备份只能更新自有行。track 已入队后若标记写入失败最多三试、总计 20 秒，仍失败返回 503。跟踪冲突只记日志。后台仅在待处理、未登记且发送人匹配时尝试续期。登记或证实回退后释放 | [NftClaims](NftClaims.tla) 枚举原计划、刷新计划、竞争者，共用 NFT、共用费用、两者共用及 Muse 免费四种组合。5 分钟一步，区分过期未清扫和不存在。以 claim 原子调用为粒度，验证整组占用与已提交锁不被转走，不保证离线钱包永不迟发 |
| GET /launch-fee-quote、/nft-status，register、[nft-launch.ts](../../server/nft-launch.ts)、[nft-reverify.ts](../../scripts/nft-reverify.ts) | NFT 模式依赖开关和数据库约束。预览要求同链 ERC721 持有人或授权代理、无已验证币、工厂可用。Muse 免费，其他要求付费。稳定币按支持链、最早区块和精确转账核验，原生币按平台 MAC、纯转账金额及挖矿窗口核验。付款与所有权可变结果在回执年龄 ≤600 秒重试，之后缺失判拒绝，未确认或 RPC 故障可能留下待核验。原预览查最新控制权，备份及 CLI 查回执块。已核实费用即使所有权被拒也保留。登记遇唯一索引冲突可降级拒绝，CLI 报冲突。verified、rejected 不再复核 | [NftSettlement](NftSettlement.tla) 两个币，四类资源冲突，读取与提交可交错。检查唯一验证、唯一消费与终态不回退。legacy 取无历史费用字段的一类。未覆盖所有历史脏数据、同一币上多个 CLI 竞争、删除后的再次注册 |

## 其余读取与存储边界

- `/nft-collections`、`/nft-tokens` 仅在 4663 查询，列表的已发行状态取已验证币。NFT 目录过滤剔除 rejected，`/nft-treasury` 仍收录这些币的资产和费用。读取余额或费用部分失败时返回降级结果且不写 15 秒缓存。模式和工厂探测失败有 60 秒重试窗口，已确认的数据库约束或非空工厂代码判定可沿用到进程结束。模型把这些只读结果作为输入。
- `/quote` 按买卖方向选输入币和精度，池锁定状态、PoolId、配对及同区块价格和输出通过才给 60 秒报价，费用证据不完整返回空费率。`/fees/:address` 取 LP 和 Hook 两种应收。单一请求不改变登记或授权状态，未单列为资金转移。
- [plan-storage.ts](../../server/plan-storage.ts) 对新预览只留一份 calldata，读时恢复，旧格式直接读。SQLite 保护集合与 PostgreSQL protected_at 对应。清理只删超 30 天的失败、已替换队列行以及既未保护又无队列引用的过期预览。SQLite 先删预览再删队列，PostgreSQL 顺序相反，同一轮可能相差一次清理。[最后一版清理函数](../../supabase/migrations/20261020032752_token_posts.sql) 及 [两个存储实现](../../server/store.ts) 可核对。模型只检查删除前提，不验证序列化、备份迁移或真实数据库隔离。
