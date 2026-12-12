# 运行时、并发、存储与发布

## 流量怎样进入系统

| 模型和源码 | 真实指令与条件 | 模型范围 |
|---|---|---|
| [Dispatch](Dispatch.tla) · [app](../../server/app.ts#L71)、[Worker](../../worker/index.ts)、[Node](../../server/index.ts) | 解析路径和链，选择主网服务或本地 fork，分流 HTTP、只读 RPC、原始 Webhook、行情流。旧版 /rpc/robinhood 不接受显式链前缀。V3 Webhook 只有 4663，V4 接受两链 | 两个主网宿主和两种 fork，枚举无链、两链和错误链。只读许可按布尔值输入，检查转发目标，不对 HTTP 解析器做等价验证 |
| [Admission](Admission.tla) · [abuse](../../server/abuse.ts)、[请求体](../../server/http-security.ts)、[WebSocket](../../server/swap-limits.ts) | 来源按 IP 或 IPv6 /64 分桶。读、工作流、恢复、上传的全局和单来源并发分别为 44/12、16/4、8/2、4/2。并发占用在计数窗口重置时仍保留。失败、断开与正常结束释放。流先预留再查池，接通后占用宿主名额 | 3 个请求、2 个来源。各类压至总数 2、每来源 1。高成本路径和挑战历史简化为成本计数、阈值与通行缓存。只检查占用、需挑战的请求完成校验和恢复免挑战。Webhook 的预读与正式处理分开见行情说明 |
| [Capacity](Capacity.tla) · [PreviewQueue](../../server/abuse.ts#L102)、[预算](../../server/runtime-policy.ts)、[存储](../../server/store.ts#L177)、[SQL](../../supabase/migrations/20261007094402_runtime_safety_controls.sql#L50) | 按规范化请求体摘要合并在途任务。已完成结果另按请求 ID 和摘要保留 5 分钟，最多 128 项。无 ID 或新 ID 可重做。进程最多 4 个运行、8 个等待，2 秒超时。验证过到账的恢复请求才可使用预留预算。先检查熔断，再检查各窗口，一次记账。任务失败也可能已耗预算 | 3 个键，压为 1 个运行和 2 个等待。合并队列与短长预算的行为，不模拟真实两个进程的并行度。短窗普通/恢复上限为 2/3，长窗为 3/4。用相邻两个离散窗近似滚动时间，在完成动作内归并预算与任务结果。检查队列唯一性、容量和额度 |
| [PreviewLease](PreviewLease.tla) · [prepare 路由](../../server/app.ts#L472) | 双链共享 4 个跨进程名额，所有者 UUID。占用 240 秒，60 秒续租，客户端离开不取消工作。完成后停表、等续租、按所有者释放 | 只看最后一个名额和两个竞争者。区分续租进行中、SDK 返回、释放和响应，包含过期与新所有者接管。停止计时后等待在途续租结束，失败时拒绝发布结果 |

请求总量和成本在源码中另有限额。每来源每分钟总计 180、昂贵操作 20、恢复 120。特定工作流 1 分钟超过 16 次或 5 分钟超过 40 次、代币图片 5 分钟超过 6 次触发挑战，成功通行 5 分钟。挑战不可用时可能返回 429。常规 JSON 64 KiB，登记恢复 256 KiB，Webhook 1 MiB。Worker 读取超时 10 秒。LI.FI 为每分钟 80、两小时 9600，准备为每分钟 40、每天 2000，两者预留 20%。Pinata 每天 100。数值来自源码，未按原始规模遍历。

## 控制、定时执行与备份

- [Control](Control.tla) 对应 [config/currentSigningControl](../../server/service.ts#L278)、[runtime-control](../../scripts/runtime-control.ts)。status 获取版本，pause / resume 需理由和匹配版本，提交递增。主网缺记录默认暂停，读取失败禁止签名。图缓存 60 秒，展示读取可合并，fresh 不复用旧图，较早展示请求不能覆盖刷新结果。每次读取独立叠加持久开关，fork 另走本地配置。模型只检查主网两位控制写入者、一次版本读取结果和图更新的相对顺序，不保证钱包签字时状态仍未变。
- [Maintenance](Maintenance.tla) 对应 [alarm](../../worker/index.ts#L176)。普通请求或 Webhook 在无闹钟时安排执行。刷新运行时、清理、恢复发行，随后即使前序失败也尝试 Notify 和成交最终性，记录结果，再定时 30 秒。只有四阶段都成功且已计数的工作量均为零才标 idle。假设定时服务、记录和重新设闹钟成功，采用弱公平检查反复调度。Node 的周期任务独立触发 cleanup、reconcile 和 webhook 协调，未调用同一套 maintain。关闭时有 10 秒强退计时。模型只对 Worker 检查活性。
- [Restore](Restore.tla) 对应 [数据库 CLI](../../scripts/database.ts)、[SQLite](../../server/store.ts#L310)、[最后一次 SQL 定义](../../supabase/migrations/20261212000000_retire_buyback_ledgers.sql#L27)。备份文件独占创建。CLI 只接受 restore- 隔离目标，Postgres 函数接受 v1–v3 并保留现有控制记录。SQLite 只收同链 v3 空目标，含控制表。恢复时旧发帖密钥被撤销，共享图片额度取最大值。模型假定快照含业务行，最多两份计数，检查拒写生产 CLI 目标、保留控制及 SQLite 额度不下降。未模拟直接调用数据库函数、表结构兼容性和中途断电。
- [Release](Release.tla) 对应 [发布策略](../../scripts/release-policy.ts#L135)、[发布实现](../../scripts/release.ts#L284) 和 [CI](../../.github/workflows/deploy.yml)。冻结构建、检查 master 和回滚兼容、上传、发布不可变附件、创建部署、复核版本与开关、激活、核验、报告。失败后只读检查当前版本和回退条件，记录需要人工恢复、状态检查失败、被安全策略阻止、无需操作或已有外部变更。模型允许独立发布者改动在线指针，成功只表示先前核验和报告已完成。假设操作最终返回，弱公平检查流程终止。未校验外部平台的互斥性、构建内容或云端接口语义。

## 资产验证与缓存

[AssetProbe](AssetProbe.tla) 对照 [stocks](../../server/service.ts#L204)，跟踪一个发起者和一个加入者。选定区块后每批 6 个资产，单个探测异常转换为未验证结果。全验证且无警告缓存 5 分钟，有警告缓存 1 分钟，两者都重置失败次数。部分失败或整个网络检查失败时缓存 1、2、4、8、16 分钟，后续维持上限。模型用分钟计时，合并单个资产的结果，检查退避、缓存命中和警告处理。

## 三项回归检查

- [预览](../../tests/runtime-safety.test.ts) 的 `NoSuccessAfterFailedRenewal` 检查 SDK 返回时仍有续租在途的情况。先停表、等待续租、按所有者释放，然后才能决定是否返回结果。续租失败时返回 429，任务不进入成功缓存。
- [发布](../../tests/release-policy.test.ts) 的 `NoExternalRollbackOverwrite` 检查激活尝试之后，其他发布者切换的版本不被本次恢复流程覆盖。每次运行最多发起一次部署。候选失败后只读回查，若仍是该候选则标示人工处理或安全阻断，保持既有发布前安全审查。未对外部发布者与首次激活之间的互斥作出保证。
- [资产探测](../../tests/review-regressions.test.ts) 的 `SameProbeResult` 确保网络检查失败的降级发生在共享 Promise 内，发起者、跟随者与缓存命中者拿到同一结果，只累计一次失败。
