# 资料、帖子、密钥和媒体

| 模型 | 入口和源码 | 有效指令及状态变化 |
|---|---|---|
| [Profile](Profile.tla) | [saveTokenProfile](../../server/token-profile.ts)、[服务层](../../server/service.ts#L1360)、[条件写入](../../supabase/migrations/20261017120000_profile_snapshots.sql) | 非 fork 代币通过规范链接、时间窗、签名及所有者校验。普通币认创建者，NFT 资料接受控制者。写前读旧时间，真正提交时再比较 issuedAt。较大者可写，旧签名无法覆盖。成功且无并发覆盖时才用返回值更新缓存，存储结果不确定时清缓存并提升计数，使旧读取失效 |
| [Posts](Posts.tla) | [TokenPosts](../../server/token-posts.ts)、[SQLite](../../server/post-store.ts)、[Postgres](../../supabase/migrations/20261020032752_token_posts.sql#L22) | 非 fork、同链已登记代币。所有者签名创建、列出和撤销 key 或删除帖子，NFT 只认当前持有人。Bearer 请求读摘要、检查有效期、再查持有人，已换手则撤销并拒绝。写入步骤再次核对 key 有效期和撤销标记。发布按 token 和幂等键判重，内容不同时冲突，相同内容返回原记录。已删项只返回删除标记，不重建。删除可用所有者或有效 key。列表跳过已删项 |
| [Media](Media.tla) | [上传流程](../../server/token-posts.ts#L156)、[TokenImages](../../server/token-images.ts)、两个存储的 mediaReserve、mediaComplete、mediaRelease 和 mediaFail | 相同 token 和图片摘要，ready 直接返回，未过期 pending 拒绝并发，过期可换租约。上传前记入密钥与当日额度，成功后再次验权且仅有效租约可完成。上传前预算拒绝归还原日图片额度，密钥分钟计数不退。其余失败不退，过期写入不得覆盖新租约。外部已固定的文件可能没有已发布记录 |

**边界**

- Profile 取三次已通过签名和所有者校验的保存、一个并发读取、一个运行时。验证数据库时间单调、缓存来源和读写顺序。资料缓存保留 60 秒。读取超时时可带上次时间标 stale，没有缓存则 unavailable。清理会保留 profile 快照。
- Posts 取一个代币、两位所有者、一个 key、一个幂等键、两种正文摘要。模型的 charged 是压缩的每密钥预算，用上限 2 检查重放不重插。真实限制包括每币最多 5 个有效 key，有效期 30 天，所有者签名窗口 10 分钟，单 key 每分钟 10 次，单币发帖每分钟 2、每天 60，删除每分钟 30。签名计算、合约钱包和链上所有权在数据库事务外，只把校验结果作为输入。
- Media 取一个摘要、两个租约、同一额度日，模拟本地两库收费先提交共享库，退款先提交代币库。两步之间崩溃可能保守地多占额度。Postgres 在单事务更新。源码租约 120 秒、每币每天 10 张、跨链每天 50 张。普通代币图片没有帖子租约，直接按内容摘要合并并复用 Pinata 快照。格式校验、压缩、外部文件存续与跨日计数不在模型内。

**缓存回归**　`NoStaleCacheAfterReplies` 要求所有写入响应都已处理时，缓存如存在就必须与已提交的最新资料一致。每次保存记录开始时的完成计数。若返回时计数已变，保留同样新或更新的已知值，否则使缓存失效，由下次读取回源。结果不确定也会提升计数。[真实签名和 SQLite 回归测试](../../tests/token-profile.test.ts) 覆盖新保存已提交但回包丢失、旧保存最后才返回的顺序。
