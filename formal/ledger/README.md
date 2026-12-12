# 在线批次与审计

[AuditPages](AuditPages.tla) 把两个公开批次和一个内部审计 ID 放入同一插入序列，载荷为缺失或两个版本值。抽象一次扫描，页面大小 1 或 2。允许扫描间新写入、旧状态更新和同一审计记录并发提交。

| 入口 | 条件和变化 |
|---|---|
| [SQLite Store](../../server/store.ts#L255)、[Supabase Store](../../server/supabase-store.ts#L143) | 更新原 ID 不改 rowid 或 sequence，新增按插入顺序排在前面。按序号降序读取，下一页严格小于上次尾行。序号以十进制字符串传递，模型用连续顺序代替可能有空隙的序号。 |
| [Base 历史接口](../../server/app.ts#L346)、[旧批次遍历](../../server/buyback-batches.ts#L71)、[Base keeper](../../scripts/base-buyback-keeper.ts#L49) | 读取上限 100。接口先分页再隐藏 internal_native_ 记录，显式给 limit 才返回下一页游标。即使一整页都被过滤，下一页仍取原始页尾。keeper 另检查游标重复。 |
| [审计 RPC](../../supabase/migrations/20261009221226_buyback_stable_pagination_and_anchors.sql#L8)、[身份缓存](../../server/contract-identity.ts#L17)、[激活记录](../../server/base-activation-record.ts#L129) | 只对 internal_native_ 审计记录按完整载荷做 CAS，不符返回 false。身份缓存重读并校验获胜者，激活记录走待确认分支。SQLite 用立即事务，Supabase 用事务锁和行锁。[本地运营缓存](../../scripts/base-audit-store.ts#L68) 使用文件锁、临时文件和改名。 |

模型检查旧序号稳定、审计失败不改数据、公开列表无内部记录、首屏时已存在的公开 ID 最终各出现一次。最后一项采用弱公平假设，读取持续可行时调用者最终会取下一页。假设扫描期间不物理删除、序号按可见插入顺序增长、协议类别不变、CAS 各步骤具有原子性。未模拟文件锁故障、数据库事务乱序可见、相同载荷再次出现前的修改历史或跨页一致的值快照。

## 已退役的账本

历史 Vault/Custody 提交函数允许把游标退到高度 0，却保留高度 1 的事件。当前服务已无相应调用。新安装不再创建这两套账本，已有库应用[退役 SQL](../../supabase/migrations/20261212000000_retire_buyback_ledgers.sql) 后，旧写入函数与校验函数被移除，已有历史表和行原样保留。备份和恢复只处理在用表。[数据库回归](../../tests/runtime-database.test.ts) 检查旧入口不存在，[SQLite 回归](../../tests/lightweight-round11-cleanup.test.ts) 检查旧表不会被重新创建。
