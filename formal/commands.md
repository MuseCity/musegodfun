# 从请求找到状态变化

下表逐一对照 `createApp` 的 51 个显式 HTTP 方法和路径组合。数组别名分开计数，同一路径的读写分开计数。未单独计算框架自动产生的 HEAD、OPTIONS 和匹配失败的兜底处理。模型链接指向相关部分，某些只读入口只在调用方模型中使用结果。静态探针与两条已停用的指令只返回固定结果，标为“无状态”。

[双链路由](../server/app.ts#L674) 和 [Worker](../worker/index.ts) 接收 `/api/chains/{4663|8453}/…`，将前缀移除后分发。无链前缀默认进 Robinhood，本地 fork 使用所选链。Webhooks 强制显式链。非法链返回 400，本地未加载的目标链返回 422。对应 [Dispatch](runtime/Dispatch.tla)。进入 handler 前仍可能因请求头、正文、并发、挑战或格式被拒绝，见 [运行时说明](runtime/README.md)。

| 指令与源码 | 主要分支和效果 | 相关模型 |
|---|---|---|
| [`POST /api/webhooks/alchemy/v3`](../server/app.ts#L164) | 4663 的 V3 原始交付。认证后按代次和序号更新，乱序或重复按游标处理 | [Notify](market/Notify.tla)、[SwapCursor](market/SwapCursor.tla) |
| [`POST /api/webhooks/alchemy/v4`](../server/app.ts#L164) | 两条链的 V4 原始交付。重组只替换本类型，区块核实再跨类型清孤块 | [Notify](market/Notify.tla)、[SwapCursor](market/SwapCursor.tla) |
| [`GET /healthz`](../server/app.ts#L204) | 静态存活探针，成功只说明处理器响应 | 无状态 |
| [`POST /api/token-images`](../server/app.ts#L205) | WebP 检查 → 摘要命中或合并上传 → 预算 → Pinata → 快照。帖子租约仅用于帖子图片 | [ClientImage](client/ClientImage.tla)、[Media](community/Media.tla) |
| [`GET /readyz`](../server/app.ts#L215) | 15 秒合并网络及存储检查，叠加本次控制状态。可用性与允许签名分开 | [Control](runtime/Control.tla)、[Maintenance](runtime/Maintenance.tla) |
| [`GET /api/readyz`](../server/app.ts#L215) | 同 readyz，Worker 显式链入口重写至 /readyz | [Control](runtime/Control.tla)、[Maintenance](runtime/Maintenance.tla) |
| [`GET /api/market/summaries`](../server/app.ts#L243) | 最多 30 个地址，按币独立回退，有链上覆盖时合并最新成交 | [Snapshots](market/Snapshots.tla)、[SwapCursor](market/SwapCursor.tla) |
| [`POST /api/launch/track`](../server/app.ts#L264) | 队列已满拒绝，交易与计划匹配后入队，NFT 提交占用不确定可返回 503 | [LaunchQueue](launch/LaunchQueue.tla)、[NftClaims](launch/NftClaims.tla) |
| [`GET /api/config`](../server/app.ts#L285) | 读取配置图并重读持久开关，读失败关闭签名 | [Control](runtime/Control.tla) |
| [`GET /api/first-buy/prices`](../server/app.ts#L286) | 按资产返回可用价格，允许空值。全空且容量不足才报告预算错误 | [FirstBuy](launch/FirstBuy.tla)、[Capacity](runtime/Capacity.tla) |
| [`POST /api/first-buy/quote`](../server/app.ts#L290) | 预检后选择直接包装或兑换，返回有时效的支付请求 | [FirstBuy](launch/FirstBuy.tla) |
| [`POST /api/first-buy/verify`](../server/app.ts#L297) | 核实调用、事件、确认数、净额，决定等待、回退或可恢复 | [FirstBuy](launch/FirstBuy.tla) |
| [`GET /api/first-buy-lock/:address`](../server/app.ts#L301) | 同区块核对锁仓和可领余额，登记状态只影响来源标记 | [FirstBuyLock](launch/FirstBuyLock.tla) |
| [`GET /api/buyback/engine`](../server/app.ts#L304) | 4663 引擎与 8453 收集器分别读取，快照供展示，执行前另验 | [Selection](keeper/Selection.tla)、[BaseCollector](contracts/BaseCollector.tla) |
| [`GET /api/buyback/summary`](../server/app.ts#L312) | 仅主网，计数器完整才刷新，失败保留旧样本并标 stale，完全缺失返回不可用 | [Totals](keeper/Totals.tla) |
| [`POST /api/buyback/engine/quote`](../server/app.ts#L317) | 4663 同时只做一次转换预览，核实路径和模拟后返回。8453 返回 410 | [Conversion](keeper/Conversion.tla) |
| [`GET /api/buyback/stats`](../server/app.ts#L335) | 从同一 summary 派生总供应和销毁余额，不完整即拒绝 | [Totals](keeper/Totals.tla) |
| [`POST /api/buyback/quote`](../server/app.ts#L344) | 手动回购报价已停用，410 | 无状态 |
| [`GET /api/buyback/batches`](../server/app.ts#L346) | 仅 Base 历史记录，按不可变序号分页，过滤内部审计记录 | [AuditPages](ledger/AuditPages.tla) |
| [`POST /api/buyback/batches`](../server/app.ts#L358) | 手动创建 Relay 批次已停用，410 | 无状态 |
| [`GET /api/buyback/batches/:id/step`](../server/app.ts#L359) | 只读取已提交源步骤或准备历史 burn，后者检查目标链当前签名配置 | [RelayRecovery](keeper/RelayRecovery.tla) |
| [`POST /api/buyback/batches/:id/track`](../server/app.ts#L368) | 同 nonce 核对原交易、替代、取消或回退，随后重新对账 | [RelayRecovery](keeper/RelayRecovery.tla) |
| [`POST /api/buyback/batches/:id/reconcile`](../server/app.ts#L373) | 清零展示金额并重查两链证据，不确定时停止下一步 | [RelayRecovery](keeper/RelayRecovery.tla) |
| [`GET /api/stocks`](../server/app.ts#L377) | 同块分批探测并缓存，失败退避。整次失败时，所有合并的请求共用降级结果 | [AssetProbe](runtime/AssetProbe.tla) |
| [`GET /api/tokens`](../server/app.ts#L381) | 完整、游标或 NFT 列表。隐藏标记与公开 NFT 过滤不同，游标取原始页末项 | [ClientCatalog](client/ClientCatalog.tla)、[NftSettlement](launch/NftSettlement.tla) |
| [`GET /api/musegod`](../server/app.ts#L404) | 同一时刻共享身份读取，成功缓存 60 秒 | [Quote](market/Quote.tla) |
| [`GET /api/musegod/market/:section`](../server/app.ts#L405) | 固定 MUSE 池的汇总、蜡烛和成交，历史页使用 before | [Snapshots](market/Snapshots.tla)、[SwapCursor](market/SwapCursor.tla) |
| [`POST /api/musegod/quote`](../server/app.ts#L412) | V3 身份、模拟、复核区块与耗时，买卖使用不同输入 | [Quote](market/Quote.tla)、[ClientTrade](client/ClientTrade.tla) |
| [`GET /api/tokens/:address/market/:section`](../server/app.ts#L417) | 普通币的汇总、蜡烛和成交叠加链上覆盖。holders 直接不可用 | [Snapshots](market/Snapshots.tla)、[Reinclusion](market/Reinclusion.tla) |
| [`GET /api/tokens/:address`](../server/app.ts#L431) | 币不存在则 404，池状态或附加资料失败可降级返回，标出隐藏币 | [Profile](community/Profile.tla)、[ClientCatalog](client/ClientCatalog.tla) |
| [`POST /api/tokens/:address/profile`](../server/app.ts#L440) | 验证签名、时钟和所有者，按 issuedAt 条件写入，处理迟到或丢失的响应 | [Profile](community/Profile.tla) |
| [`GET /api/tokens/:address/posts`](../server/app.ts#L442) | 过滤已删除项，按 createdAt 和 id 倒序分页 | [Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/posts`](../server/app.ts#L443) | 发布时复核 key、媒体和请求摘要，新建 201，同内容重放 200，异内容冲突 | [Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/posts/images`](../server/app.ts#L447) | 预留租约与配额，上传后重新验权，完成、失败或返还额度 | [Media](community/Media.tla)、[Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/posts/:id/delete`](../server/app.ts#L448) | 签名或有效 key 软删除，重复删除幂等 | [Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/post-api-keys`](../server/app.ts#L449) | 持有人签名换一次明文，持久化哈希，已用 ID 不复用 | [Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/post-api-keys/list`](../server/app.ts#L450) | 签名后列出元数据，隐藏明文与摘要 | [Posts](community/Posts.tla) |
| [`POST /api/tokens/:address/post-api-keys/:id/revoke`](../server/app.ts#L451) | 所有者签名撤销，保留首次撤销时刻 | [Posts](community/Posts.tla) |
| [`GET /api/nft-treasury`](../server/app.ts#L453) | 查询关联币与两处余额，部分失败不缓存，失败读数不计为零 | [ClientTreasury](client/ClientTreasury.tla)、[NftSweep](contracts/NftSweep.tla) |
| [`GET /api/nft-status`](../server/app.ts#L455) | 模式、控制权、已验证占用与免费资格，准备时再验 | [NftSettlement](launch/NftSettlement.tla) |
| [`GET /api/nft-collections`](../server/app.ts#L457) | 按钱包列出可用集合，只读候选 | [ClientDraft](client/ClientDraft.tla) |
| [`GET /api/nft-tokens`](../server/app.ts#L458) | 按集合列出候选和已发行提示，不授予发行资格 | [ClientDraft](client/ClientDraft.tla) |
| [`GET /api/launch-fee-quote`](../server/app.ts#L460) | 按付款人生成短期原生币费凭据，稳定币路径无需该凭据 | [NftSettlement](launch/NftSettlement.tla)、[ClientFee](client/ClientFee.tla) |
| [`POST /api/launch/validate`](../server/app.ts#L461) | 校验现有预览，签名前复查并申请独占资源 | [LaunchPlan](launch/LaunchPlan.tla)、[NftClaims](launch/NftClaims.tla) |
| [`POST /api/launch/prepare`](../server/app.ts#L472) | 当前签名开关、恢复证明、请求合并、预算与跨链租约 → 存预览 | [LaunchPlan](launch/LaunchPlan.tla)、[PreviewLease](runtime/PreviewLease.tla)、[Capacity](runtime/Capacity.tla) |
| [`POST /api/launch/simulate`](../server/app.ts#L521) | 模拟前后复核，拒绝失效或变动的请求 | [LaunchPlan](launch/LaunchPlan.tla) |
| [`POST /api/launch/register`](../server/app.ts#L526) | 主链回执与历史策略 → 补计划或保护 → 核对旧锚点 → 原子写目录、确认并处理替代项 | [LaunchEvidence](launch/LaunchEvidence.tla)、[LaunchQueue](launch/LaunchQueue.tla)、[Handoff](launch/Handoff.tla) |
| [`POST /api/quote`](../server/app.ts#L535) | V4 同区块读池价与报价，验证滑点下限，费率证据不足时返回 null | [Quote](market/Quote.tla)、[ClientTrade](client/ClientTrade.tla) |
| [`GET /api/fees/:address`](../server/app.ts#L556) | 并行读取 LP 和 Hook 两类待领金额，签名由钱包端处理 | [ClientCommands](client/ClientCommands.tla) |
| [`POST /api/rpc`](../server/app.ts#L582) | 只读 RPC 方法集合，按当前已选择的服务转发 | [Dispatch](runtime/Dispatch.tla) |
| [`POST /api/rpc/robinhood`](../server/app.ts#L582) | 旧版次级只读入口，显式链前缀和本地 fork 禁止该组合 | [Dispatch](runtime/Dispatch.tla) |

## 不经过上表的指令

| 指令与来源 | 主要分支和效果 | 说明 |
|---|---|---|
| [浏览器](../src/App.tsx) 路由、按钮、钱包事件、页面恢复和定时刷新 | 切换上下文、丢弃迟到响应、持久化待确认交易、恢复后续步骤 | [客户端](client/README.md) |
| [Node](../server/index.ts) 的旧 token 链接、静态文件、启动与关闭 | GET 旧地址 308，已知页面 200，未知页 404。启动检查，周期维护，信号先停止计时器与流，再关闭服务和数据库 | [运行时](runtime/README.md) |
| [Worker](../worker/index.ts) fetch、alarm、绑定更新 | 选择 DO，环境改变时重建服务实例，保留共享入口对象。清理、发行、Webhook、最终性逐阶段维护 | [维护](runtime/Maintenance.tla) |
| [WebSocket](../server/swap-node.ts) `GET /api/chains/{chain}/market/stream?pool=…` | 预留名额、核对池、升级、按池广播，异常和客户端写入关闭 | [行情](market/README.md) |
| [数据库](../server/store.ts)、[Supabase](../server/supabase-store.ts) 和 [迁移](../supabase/migrations) | 事务提交、条件写入、唯一性、重试、清理及恢复 | [发行](launch/README.md)、[资料和帖子](community/README.md)、[账本](ledger/README.md) |
| [合约入口](../contracts/src) 及内部回调 | 收费、预算、窗口、延迟治理、结算、局部失败和整笔回滚 | [合约](contracts/README.md) |
| [runtime-control](../scripts/runtime-control.ts)、[database](../scripts/database.ts) | status、pause、resume、backup、restore | [运行时](runtime/README.md) |
| [nft-reverify](../scripts/nft-reverify.ts)、[report-nft](../scripts/report-nft.ts) | 复核未定记录或生成只读报表 | [发行](launch/README.md) |
| [alchemy-webhooks](../scripts/alchemy-webhooks.ts) | 查询远端并与目录对比，实际变更由链运行时维护 | [行情](market/README.md) |
| [Base](../scripts/base-buyback-keeper.ts)、[Robinhood](../scripts/buyback-keeper.ts) 与两个 wrapper | 审计、模拟、启动确认、交接、轮询、签名前验证、提交、日志、复核和退出 | [回购](keeper/README.md) |
| [部署脚本](../scripts)、[切换记录](../scripts/record-engine-cutover.ts) | 预检、演练、登记、验证与激活 | [部署](deployment/README.md) |
| [工作流](../.github/workflows/deploy.yml)、[发布](../scripts/release.ts) | 构建冻结、候选上线、核验两域名、失败后只读检查和报告 | [发布](runtime/Release.tla) |

构建产物生成、依赖与测试夹具的内部控制流不作为产品指令。分支索引仍扫描 scripts 下非 test- 的验证、构建和辅助脚本，便于定位边界。
