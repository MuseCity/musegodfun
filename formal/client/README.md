# 浏览器端的状态与指令

下面的路径均相对 `src/`。每个 `Client*.tla` 只保留一种问题所需的状态，入口为 `Init`，一步为 `Next` 中的一个动作。未通过前置条件的指令通常保持原业务状态或退出当前尝试。状态数不能相乘推断整个网站的覆盖率。普通配置检查状态不变量和部分相邻步骤的安全性质，不假定用户一定签名、服务一定恢复或交易最终上链。

## 跨标签交易历史

`lib/transactions.ts` 的 `saveTransaction` 以网络和小写哈希为键，主网使用 `musegod.transactions.v2.<chainId>.<hash>`，分叉使用 `musegod.transactions.v2.31337.<deploymentChainId>.<hash>`，未指定分叉部署时按 8453 处理。不同交易各自写入，`updateTransaction` 只读目标键，签名前的 `assertTransactionStorage` 单独写入并删除探针。旧版整表不参与读取或迁移。

`transactions` 逐键解析并检查键和值的网络与哈希，单条损坏不会阻断其他交易。所有 pending 以及尚未登记的发行、首购付款、领取和回购成功或替换、取消记录都保留。其他行按时间排序，同一时间用键排序，仅展示最新 200 条。保存已结算行时会复核并清除超限的已结算记录。

| 模型动作 | 对应操作 | 常规 `ClientHistory.cfg` 检查 |
| --- | --- | --- |
| Prepare、Save | 同源两个标签各自准备并保存一条不同的广播 | 已保存的待确认交易不丢失，未写入的行不出现 |
| Advance | 广播获得成功回执，再完成登记 | 即使另一个标签正在清理，待登记行也保留 |
| Scan、Remove、Finish | 挑选过期记录、逐键复核并删除、结束清理 | 保留最新结算行，两个标签都完成后满足容量限制 |

模型把 200 条上限缩小到 1 条，初始已有一条旧结算记录。假设存储操作成功、每个标签只推进自己的交易且结算状态不倒退。模型不覆盖同键并发更新、浏览器存储配额、外部清空和枚举期间跨进程可见性。`tests/transaction-history-network.test.ts` 在第二笔交易写入前插入第一笔的完整写入，检查历史与后续更新。`tests/readonly.test.ts` 使用实际的 200 条上限，检查清理后仍可恢复待确认与待登记记录。

## 路由、网络、钱包与请求

| 模型 | 入口和指令 | 关键条件与跳转 |
| --- | --- | --- |
| ClientSession | `App.tsx` 的 `navigate / App`，`lib/network.tsx` 的 `pathChain / NetworkProvider` | 点击链接、前进、后退更新路径。首页、发行、奖励、回购、代币、NFT 和 404 分流。裸代币路径归到 Robinhood。链前缀优先，回购无查询参数默认 4663，其他无链参数的站内跳转沿用当前链。仅 4663 的特定地址进入 MUSEGOD 专页。详情页切链转到发行页。初次无显式网络时，本地分叉配置只在导航版本未变时接管。 |
| ClientSession | `lib/resource.ts` 的 `useResource`，`lib/wallet.tsx`，`lib/wallet-connection.ts` | 相同资源刷新保留旧值，跨链或路径清空，过期请求丢弃，配置加载失败按错误分类重试。发现 EIP-6963 钱包或浏览器后备钱包后按保存的 rdns 恢复，主动连接改用请求授权。选钱包先清账号与链，同一提供者限一条未决连接请求，30 秒超时。账户变化重读链，链变化重读账户，旧 epoch 的异步结果失效。断开清空选择。切钱包链独立于页面链，只有 Robinhood 的 4902 分支尝试加链。 |
| ClientApi | `lib/api.ts` 的 `api / chainApi`，`components/TurnstileGate.tsx` | 请求进入 fetch，成功、超时或不可重试错误返回。允许重试的 GET 和指定 POST 对短等待的 429/503 最多自动补两次，排除挑战和 NFT 列表不可用。一次普通挑战可再发一次。挑战窗只接待一个请求，关闭或卸载拒绝，组件失败可重试。once 模式当次最多请求一次，验证后将 token 按路径保留 4 分钟，下一次同路径 once 调用取出即删除。 |
| ClientSigner | `lib/wallet-signing.ts` 的 `signingRequest / profileSigningRequest / postOwnerSigningRequest`，`lib/wallet.tsx` 的 `exclusive / signer / submitTrackedLaunch` | 标签内签名操作互斥。普通请求先分类，读操作直接转交，未列出的方法拒绝。签交易校验冻结请求、当下配置、RPC、钱包、链及具体业务检查。资料和 Posts 各自仅接受本次精确签名。钱包明确未处理的方法或参数拒绝才可重发同一交易。未知、超时和已取哈希的结果进入保留或恢复路径。 |
| ClientSigner | `lib/launch-intent.ts` 的 `withLaunchIntentLock / changeLease / assertLaunchIntentLock` | 同一意图优先使用 Web Locks，后备 IndexedDB 120 秒租约、30 秒续约。租约丢失后发送门拒绝，不能靠本地存储独立授权。提交标记独立于租约，实际转交钱包前写入。交付前超时终止，交付后 5 分钟超时保留标记，迟到哈希只补历史。 |

模型把配置、账户、资源路径、请求序号等归并为「当前或过期」。`ClientSession` 用 8453、4663 两个部署和钱包未连、其他链做投影，未展开每个 RPC 结果。导航统一按重新读取配置建模，实际同链路由可直接复用。签名模型以每个标签一次冻结请求为单位，两标签竞争同一意图时仅覆盖一次提交窗口，假定续约检查与交付之间不跨过租期，钱包的明确拒绝分类可靠，实际方法、参数与签名数据校验作为前提。普通交易、个人资料和 Posts 没有该跨标签提交标记。

## 发行、付款与交易恢复

| 模型 | 入口和指令 | 关键条件与跳转 |
| --- | --- | --- |
| ClientDraft | `App.tsx` 的 `CreatePage / resumeIntent / startAnotherLaunch`，`lib/draft-link.ts`，`lib/launch-intent.ts` | 按链、分叉部署、账户和意图分隔草稿、计划、付款、待确认哈希、提交标记。匿名表单连接钱包时按已有草稿和已提交记录决定沿用、恢复或另开意图。链接只导入允许的身份、费率和 NFT 字段，读一次即清除片段，等钱包与配置恢复后导入。非空草稿另存，跨链或未启用的 NFT 丢弃。旧待确认哈希须匹配历史账户和网络再迁移。 |
| ClientDraft | `lib/launch-draft.ts` 的 `draftAutosave`，`App.tsx` 的 `intentDraftDecision / adoptDraft` | 250 毫秒自动保存和跨标签 storage 事件对比表单、上次基线及最新存储。无更改保留，本地实际编辑可写入，空白或未编辑表单跟随他处更新，评审、付款、提交、未选定 NFT 等情况暂缓接收。决策与写入分步，`BlankProtection` 只约束决策时刻，不能保证随后没有并发写入。 |
| ClientDraft、ClientImage | `App.tsx` 的 `openStep / preflight`，`components/NftPicker.tsx`、`NftLaunchStep.tsx`，`lib/nft-client.ts` | 普通模式从身份页开始。NFT 模式先选集合、选择未发行 NFT 或手输，失败可分别重试。按 NFT、账户、链和尝试次数复核 ERC-721、控制权和发行占用。Muse 免费，其他须有付款记录。前进检查中间步骤，退回允许，最终评审再核验身份、图片、配对、首购金额、滑点及锁定能力。 |
| ClientImage | `lib/nft-image-prefill.ts` 的 `prefill / upload / edit / changeNft / replace`，`lib/image-upload.ts` | 自动填充只替换空白或仍属于此前预填的值。手动上传优先，修改图片、替换草稿、卸载使旧任务失效。转换、上传、应用分步，过期响应不改当前值。名称和符号按当前值与已识别的 NFT 身份匹配，主动换 NFT 清除仍归它的字段。 |
| ClientFee | `lib/use-launch-fee.ts`，`lib/send-record.ts` 的 `recordAtBroadcast / resolveSentTransaction`，`lib/use-send-poll.ts` | 每钱包每部署共享一个发行费记录。稳定币直接准备，ETH 报价少于 10 秒重新展示。交付钱包前记 sending，哈希转 pending，明确未处理或拒绝才可直接清理。稳定回执成功转 paid，失败、有效替换或实测 nonce 被其他交易消耗可解除。预测 nonce 不能独自证明取消，继续检查后续三个位置。只有无哈希且结论未知才提供手动放弃本次发送，另有已付费被使用或判无效后的清理路径。 |
| ClientLaunch | `App.tsx` 的 `simulate / confirmLaunch / convertPayment / acceptPriceChange / launch`，`lib/first-buy-wallet.ts`、`launch-wallet.ts` | 普通发行只在确认时准备，遇警告停下，剩余超 90 秒可复用。直接首购或兑换首购在打开评审时预览。兑换报价不足 15 秒刷新，授权非零且不等额时先清零再按额授权。成功后按实收量重算计划。首购签署窗口不足 60 秒或完成授权后刷新，跌破接受下限需重新同意。余额、授权、模拟输出、Gas、配置及签名前复验通过才交付。 |
| ClientLaunch | `App.tsx` 的 `recoverPayment / recover / register / reopenLaunchedDraft`，`lib/first-buy-recovery.ts` | 无哈希可手填，按发送者、调用和意图匹配。授权恢复、付款确认、发行登记分支独立，未决保留，确认失败或取消可重试。重载后付款实收必须重验。发行成功仍需登记，登记失败留待恢复。只有绑定且核验一致的付款才随登记清除。成功后匹配草稿回到起始步骤并导航到详情页。 |
| ClientRecovery、ClientHistory | `lib/wallet.tsx` 的 `confirmed`，`components/TransactionHistory.tsx` 的 `recoverHash / checkHistoryTransaction`，`lib/recovery-backoff.ts` | 广播记 pending，调价替换另存新哈希，取消与换交易链接原行。核对网络、区块哈希和两次确认。历史按当前账号筛选，主网可跨两链查，分叉限定部署。每 15 秒轮询，失败指数退避至 10 分钟并尊重更长服务端等待。手动查已有哈希保留指纹，新哈希验证发送者再按目标识别发行或普通恢复。 |
| ClientRecovery | `lib/musegod-recovery.ts`，`lib/transactions.ts` 的 `applyBuybackRecovery`，`components/TransactionHistory.tsx` | MUSEGOD 原回执缺失时只凭实测 nonce 扫描稳定区块，每轮最多 16 块，指纹一致认调价，空 EOA 自转认取消，其余记替换。付款复核同一回执，首购领取复核净转入和仓位，发行成功补登记。旧回购批次先 track 再 reconcile，此处 registered 表示已追踪，不表示已经销毁。 |

`ClientDraft` 固定一个已载入意图，用六种内容代表表单，省略存储缺失、格式转换和已保存步骤的具体值，评审为持有表单的代表。导入、旧格式迁移和作用域切换只列出转移。`ClientImage` 限两个任务、单个图片字段。`ClientFee` 按一个发送记录建模，轮询隐藏时暂停，已知哈希等待约 4 秒，未知或失败依次等待 1、2、5 分钟。模型将查链和替换判断压缩为证据类别，未展开二分查找、缓存与钱包同时返回的交错。`ClientLaunch` 假定同一意图、首购类型固定、存储正常。实收和最低输出均按核验结果分支，重新载入后必须再次获得相同证据才能沿用。`ClientRecovery` 覆盖一次历史复核，回退等待可重试，未合成多个观察者并发改写同一行的全部顺序。

## 市场、资产和内容管理

| 模型 | 入口和指令 | 关键条件与跳转 |
| --- | --- | --- |
| ClientCatalog | `App.tsx` 的 `Explore / exploreTokens`，`lib/token-catalog.ts`、`token-card-market.ts` | 切链清空，首批替换，翻页按地址合并，单页 50 条。隐藏币从探索列表排除。搜索、配对、快捷筛选、排序及列表/网格只改变展示。Robinhood 额外展示 MUSEGOD。普通摘要最多 30 个地址一批，可见时 15 分钟刷新，主币每分钟。读取失败保留未满 24 小时的旧值并标旧，到期清空。 |
| ClientLive | `components/TokenMarket.tsx`、`SwapLive.tsx`，`lib/swap-live.ts`、`swap-projection.ts` | 以链和池共享连接，隐藏断开，连接超时或错误退避。收到有效变化显示 Live，静默 30 秒撤下标记。重连、缺口、链重组触发限频 REST 恢复，重组淘汰旧请求。每个请求缓存期间推送，发布前按各段水位重放，旧请求不得覆盖更新发布的结果。 |
| ClientTrade | `components/MusegodTradePanel.tsx`，`lib/auto-quote.ts`、`price-impact.ts`、`musegod-trade.ts` | 买卖方向、数量、滑点、钱包或网络变化刷新。可见且输入有效时 600 毫秒防抖，过期最多自动刷新三次，之后手动。价格影响达到 5% 提示，达到 15% 要求确认本次报价。卖出授权不足先授权，签名前复核报价区块、路由、Gas。收到哈希后等待结果，不自动以同一输入重启报价。 |
| ClientCommands | `components/BuybackPage.tsx`、`BaseBuyback.tsx`、`BuybackEngine.tsx`，`lib/buyback-engine.ts` | Base 侧展示汇总。Robinhood 引擎刷新、读取失败或配置身份不合时禁止处理。claim、sync、burn、forward、forward_source、release_unpriced 直接进入对应检查。convert 先核报价，execute 按候选额度模拟正剩余，二者都需未过期预览再确认。钱包或配置变化令旧预览失效。成功刷新状态。 |
| ClientCommands | `App.tsx` 的 `Rewards / FeeCard`，`components/LockRecovery.tsx`、`FirstBuyLock.tsx`，`lib/wallet.tsx` 的 `claimFirstBuy` | 交易费和 LP 费查到非零值后分别领取。首购锁可用地址恢复，每 20 秒更新。限定可领取额、接收者、链及无未决领取，复核交易和仓位后签署。成功回执仍需验证来自 Bundler 的净转入。 |
| ClientTreasury | `components/NftPage.tsx`、`NftCoinCard.tsx`，`lib/nft-treasury.ts` | 单 NFT 页面排除隐藏和被拒币，奖励页最多对前 200 项查持有人。余额、归属、部署和锁分别读取。任何可签钱包可归集，必要时先部署金库，每批至多 5 个池或 10 种剩余余额。创建账户后另行初始化，第二步失败可续办。有效 NFT 可存入，只有持有人且已初始化、锁明确开放才可申请提取或锁定。 |
| ClientOwner | `App.tsx` 的 `TokenDetail`，`components/ProfileEditor.tsx`、`TokenPosts.tsx` | 普通币看创建者。NFT 资料在模式启用时允许持有人或受托人编辑，Posts 只认持有人，停发时仍可查 ownerOf。分叉禁管理。资料状态未确认时封锁编辑。Posts 列表按游标去重，加载可取消，创建、列出、撤销密钥和删除帖子分别签名。撤销与删除先确认，密钥只在创建成功后显示，保存、撤销本密钥或关闭弹窗清除展示。 |

`ClientCatalog` 跟踪一条普通币记录和一个过期请求标志。`ClientLive` 固定一个池、一个时间粒度，最多两个重叠恢复读取，两个非零水位。模型只验证发布次序、重组淘汰和重放覆盖，Live 表示近期有推送，不能据此推出恢复快照仍含该条成交。`ClientTrade` 按已通过配置及余额检查的有效输入，采用页面实际的非 LI.FI 调度分支，隐藏、修改和失败按等效阶段归并。`ClientCommands` 拆分为每次一个命令，用 eligible 代表该命令完整的外部可用性检查，预览状态指提交确认时的快照。`ClientTreasury` 和 `ClientOwner` 检查当前观测下的界面权限，未模拟签名途中所有权变化、恶意返回或真实合约执行。

## 仅登记或归并的交互

- `App.tsx` 的 TokenPage 在池缺失时每 15 秒重查，明确不匹配则停止该重试。资料异常用 15、30、60、120 秒退避，和池重试共用刷新。详情页切换 Overview/About 同步查询参数，已访问内容可保留。普通代币的 `TokenVenues.tsx` 在缺价且池可读时每分钟探价，失败保留旧值并标记，交易跳转外部站点。MUSEGOD 页面才有站内买卖。
- `components/MarketChart.tsx`、`PriceChart.tsx` 和 `lib/candle-history.ts` 管理区间、图形、悬停与向前翻页。时间按 199 根柱子对齐，首次提示历史不可用时重读首页后再试，其他失败等 30 秒。无更早数据或超过 365 天停止。切换对象中止旧分页。
- `lib/quote-clock.ts` 用服务器时间及单调时钟固定报价窗口。后续响应可校正全局时间，不重置已有报价锚点。模型只区分有效、临期与过期。钱包层旧 `buyback` 批次可对账、核步骤、签名和追踪，当前回购页没有直接调用该旧入口。
- `lib/theme.ts` 优先使用已保存主题，否则跟随系统。帮助、分享、复制、提示浮层、图片失败回退与焦点恢复分别由 `App.tsx`、`ShareDialog`、`TokenHero`、`TokenContract`、`InfoTip`、`TokenCard` 等组件控制。`ErrorBoundary` 进入故障页后可刷新或回首页。这些展示状态、输入格式、逐字符验证、React 调度、外部站点行为和字节级数据没有单独穷举。
