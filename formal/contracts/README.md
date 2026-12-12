# 合约的指令、条件与状态

范围覆盖 [contracts/src](../../contracts/src) 的十个合约。[IDopplerBundler](../../contracts/src/interfaces/IDopplerBundler.sol) 只定义结构和接口。部署后的模型以构造校验成功为初态，只有 NFT 工厂显式模拟部署。除特别标出的回滚与局部失败外，校验不通过、下游调用回退、重复执行且无持久变化均视为原地停留。交易内阶段只用于观察中间条件，未开放任意跨交易交错。每组独立穷举，跨组合约的衔接取决于下列假设。

## 发行和 NFT 归集

| 源码与入口 | 条件和跳转 | TLC 检查及范围 |
|---|---|---|
| [LaunchGuard](../../contracts/src/MusegodLaunchGuard.sol#L44) 的 `createAndBuy`、`createAndBuyLocked` | 默认零天，显式锁期只接收 0、30、90、365。输入和最低输出须为正，计价币为 ERC20，当前时间不晚于截止。双边到账准确后授权并调用 `bundle`，传入相同 cliff 与 duration。清授权并核对原余额后才能发出成功事件。任一步失败整笔回滚。 | [GuardedLaunch](GuardedLaunch.tla) 枚举额外非法锁期 1，金额 0–2，调用前钱包 3、合约 1。检查成交下限、锁期传参、余额和授权复原。只采信 Bundler 返回量，未验证实际解锁。 |
| [NftFeeVaultFactory](../../contracts/src/MusegodNftFeeVaultFactory.sol#L37) 的 `saltFor`、`treasuryFor`、`vaultFor`、`deploy` | 链、NFT 合约和 tokenId 决定地址。已有代码直接返回，否则检查本链及依赖，暂存参数、CREATE2 部署、清参数、核对地址。Vault 构造只允许 8453 和 4663，并绑定对应 initializer。 | [NftSweep](NftSweep.tla) 选一个合法键，含建仓前转入、重复部署、NFT 换手。跳过哈希计算和失败部署的临时存储。 |
| [NftFeeVault](../../contracts/src/MusegodNftFeeVault.sol#L76) 的 `receive`、`sweep` 和仅自调用的 `forward` | 每池先后尝试 initializer、Rehype，再创建并初始化 ERC-6551 账户。只要 treasury 有代码，即可尝试逐币转走全部账面余额。激活失败、已预先初始化、未列出的币和单币失败均需区分。 | 同一模型中一个池、ETH 和 ERC20 各累计至 2。检查换手不改收款账户、未部署账户不出款、局部失败时余额保留。假设标准代币转账，`sent` 记录转出量，不保证实现身份和接收方净额。 |

## 收费、偿付和额度

| 源码与入口 | 条件和跳转 | TLC 检查及范围 |
|---|---|---|
| [BaseFeeCollector](../../contracts/src/MusegodBaseFeeCollector.sol#L76) 的 `pause/resume`、`claimFees/claimFrom` | 初始暂停。治理可暂停，恢复前要核对三个代码哈希。暂停时仍能领取。两个 manager 各自校验池、份额与实收增量，一个成功即可，零收入也能注册资产。 | [BaseCollector](BaseCollector.tla) 对一个币合计成功增量 0–2，实收累计与同步累计分别至 3，余额 0–4，环境可改变余额及依赖。检查已验证标志和暂停期间的出款约束。 |
| 同上 `untrackedBalance/syncUntracked`、`releaseFees/releaseUntracked` | 核对依赖后，已验证资产的正差额可在暂停期间记入独立账户。两种转出均要求恢复、依赖未变、总负债有足额覆盖，核对双方余额并转至固定 Automation。 | 分别检查两套累计与待付余额守恒、固定收款累计匹配。不推断转入来源或代理实现。 |
| [FeeEngine](../../contracts/src/MusegodFeeEngine.sol#L192) 的 `claimFees`、`syncUntracked`、`claimAndForward` | 两个 manager 分开处理，领取和同步各要求至少一方成功。仅自身可调 `claimFrom/syncFrom/syncToken`。短缺不冲销原债务，单币读取失败可跳过。组合指令依次领取、同步、销毁 MUSE、转 WETH、转无报价资产，后面各项失败独立保留余额。 | [FeeEngine](FeeEngine.tla) 按币投影为 `Credit`、`Refresh`、`Spend`。分别模拟聚合实收 9/10/11/20（累计至 20）、一次外来转入 1 或 10 和一次扣减 1。检查账实差、类别隔离及两种收入守恒。未检查同一交易内两个币的组合回滚。 |
| 同上 [出款](../../contracts/src/MusegodFeeEngine.sol#L317) `forwardWeth`、`burnMuse`、`releaseUnpriced` 和对应的 `*Claimed*` 自调用 | WETH 和可报价资产以 300 秒对齐窗口首次记账前的 pending 除以 10 向下取整，期间新增收入不扩容。自动 WETH 路径取剩余额度。MUSE 发往 DEAD，无 feed 资产发往 Automation，两者无需额度。配置过但报价暂停或过期不能走无报价路径。 | 同一模型检查窗口快照、短缺阻止支出、不同目的地的对账。按“窗口是否已过期”折叠绝对时间，允许原始最小单位小于 10 时额度为零。未声明所有余额最终都会清空。 |
| 同上 [convertToWeth](../../contracts/src/MusegodFeeEngine.sol#L401) | 校验截止、代码哈希、报价、固定路由和接收地址。flags 0/512 要求单一执行器输入，32 要求池、金额合计和内部期限符合限制。实际输出至少为用户最低值与报价的 99% 向上取整两者之大。清授权，验证销毁报价后将所得 WETH 直发结算 Vault。 | `quoteOK` 折叠路由、报价和转账校验，转换产出 1–2 个独立单位，直接计入转发量。`QuoteChecks` 另验报价取整。未解析 ABI 或执行路由。 |

## 预言机、结算与预算

| 源码与入口 | 条件和跳转 | TLC 检查及范围 |
|---|---|---|
| [AssetFeedOracle](../../contracts/src/MusegodAssetFeedOracle.sol#L58) 的 `proposeFeed/cancelFeed/activateFeed` | 治理只能替换已配置资产的 feed，候选要区别于当前值且元数据匹配。覆盖提案重新计时，取消清空。满 7 天后任何人都可在代码哈希、元数据、价格重新验证通过时激活。 | [FeedPolicy](FeedPolicy.tla) 用三个地址、0–9 天检查生效前提、清除提案和不可改变资产类别。 |
| 同上及 [BuybackOracle](../../contracts/src/MusegodBuybackOracle.sol#L122) 的 `quoteToWeth`、`quoteWethToMuse/getQuoteAmounts` · [BudgetVault.checkPrices](../../contracts/src/MusegodBuybackBudgetVault.sol#L126) | 正 WETH 等额返回，其余检查配置、暂停状态、两路轮次与新鲜度。WETH 至 MUSE 仅固定交易对、空 data、有效金额、流动性和 1800 秒 TWAP，报价至少 2。Vault 单独比较 spot、300 秒与 1800 秒 TWAP 的上下界。 | [QuoteChecks](QuoteChecks.tla) 用过期前、临界、过期后，以及 0/1/2/99/100/101 报价，检查 98.5% 取整非零、99% 保护和 2% 偏离边界。轮次错误归一，未演算 tick、整数宽度和精度转换。 |
| [WethForwarder.forward](../../contracts/src/MusegodWethForwarder.sol#L62) | 固定 source、vault 和销毁 swapper。拒绝零额、余额不足、无限或超过 2.88 WETH 的授权。核对三方余额变化，累计转发。 | [FlashSettlement](FlashSettlement.tla) 用来源 2、初始 swapper 1，授权 0–2、超额和无限两种状态。检查转发与销毁分账。假设正常 ERC20 扣减授权。 |
| [BudgetVault.execute](../../contracts/src/MusegodBuybackBudgetVault.sol#L161) 与 [Executor.execute/swapperFlashCallback](../../contracts/src/MusegodBuybackExecutor.sol#L81) | Vault 先预占预算、检查价格、转账，亦可直接调用 Executor。仅固定 swapper 在 active 且未消费回调时进入，路由输出须覆盖应还额和最低收益。清授权并核对余额，剩余收益归调用方。Vault 路径额外核实 DEAD 实收并累计花费与销毁。任一步失败回滚。 | 同一模型分 flash、router、repay、settled、commit 或 revert。输入和应还量 1–2，输出 1–3，最低收益 0–1。检查回调次数、授权、分账、原余额隔离。假设固定 swapper 完成付款，直接调用的销毁量是模型观测值。 |
| 同上 [rollingSpent/available 和内部 FIFO](../../contracts/src/MusegodBuybackBudgetVault.sol#L73) | 300 秒半开区间合计上限 0.01 WETH，同秒合并，逐个过期或整队清空。可用量取余额与剩余额度较小者。 | [RollingBudget](RollingBudget.tla) 用 3 槽、额度 3、时刻 0–7 检查绕回、同秒合并和过期。独立逐秒日志复算每一状态的滚动支出，余额充足，只有成功结算入账。 |

交易触发条件、外部转账结果与时间有限化后，检查针对模型中的安全性质。未建模合约字节码、非标准代币、外部治理、链重组及 gas。各组的金额单位互不换算。
