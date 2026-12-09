# 企业微信家校沟通收录（学员沟通台账）设计方案

> 范围：把年级主任与家长的日常企业微信沟通自动收录进系统，形成学员维度的沟通台账（时间线 + 筛选 + 导出）。
> 依据：现有模型（Student / Guardian / SemesterKlass / Course / Attendance / UserCampuse）、权限模型（AdminAccess）、后台任务（Solid Queue）、导出与审计惯例，以及企业微信「会话内容存档」官方接口。
> 本轮交付：仅设计文档，不改代码。

---

## 1. 结论

**可行，但决定成败的不是代码，而是企微侧的三个前提。**

| 前提 | 说明 | 不满足的后果 |
|---|---|---|
| 家校会话在存档范围内 | 教育版「家校通讯录」的家长会话是否被「会话内容存档」采集，必须实测（见 §4） | 采不到家长侧消息，方案退化为「只存老师侧」 |
| 许可与配置 | 企业认证 + 按存档人数购买许可 + 可信 IP + RSA 公钥 + 存档成员范围 | 接口直接拒绝（许可 / IP / 密钥类错误） |
| 双方同意 | 员工首次使用需确认；家长微信侧会收到存档提示，可拒绝 | 未同意的会话缺失，台账必须显示覆盖率，不能承诺「全量可见」 |

推荐方案：

**企微会话存档自动同步（主） + 系统内手动补录（兜底） → 学员台账 / 时间线 / 导出。**

分期：

- **P0 台账底座与手动录入**（不依赖企微，优先交付）：沟通记录表 + 手动补录 + 学员时间线 + 筛选 + 导出。
- **P1 企微前置验证**：用测试主体确认家校会话是否在存档范围，决定是否进入 P2。
- **P2 会话存档接入**：配置页、成员 / 家长绑定、seq 增量同步、解密落库、自动来源进台账。
- **P3 运营增强**：群聊视图细化、媒体、待跟进提醒、覆盖率报表、手机端只读。

**开工前必须先做的三件实测**（§4）：①家校家长会话是否在存档范围；②家长返回哪种 external id；③撤回 / 群聊 / 媒体消息的形态。

---

## 2. 需求与现状

### 2.1 需求边界

- **要**：按学员查看「谁、什么时候、跟哪位家长、最近一次沟通是什么时候、聊了什么」；按年级 / 班级 / 年级主任 / 日期筛选；可导出。
- **不要**（本期）：家长消息推送（「家长通知」是另一条产品线）、员工话术质检评分、AI 摘要（可作 P3 扩展）。
- **不做自动绑定**：家长手机号数据脏且无唯一约束，自动写库会错绑，改为「建议 + 人工确认」。

### 2.2 现状盘点（代码事实）

| 能力 | 现状 | 位置 |
|---|---|---|
| 员工身份 | 仅 User（name + password），**无手机号 / 邮箱** | db/schema.rb:474 |
| 家长身份 | Guardian 只有 name / phone / relationship / occupation；phone 无格式校验、无归一化、无唯一索引、无时间戳；同一家长多个孩子会重复建档 | app/models/guardian.rb:1、db/schema.rb:240 |
| 学员 | 无微信 / 企微字段；has_many :guardians | app/models/student.rb:27、db/schema.rb:414 |
| 校区配置 | campuses 只有 name / school_id / reserve_min_attendances / score_entry_pin | db/schema.rb:110 |
| 消息能力 | **完全没有**：无 notifications / messages 表、无短信 / 推送 gem、无出站 HTTP 封装；ActionMailer 无可用 SMTP | Gemfile、app/mailers |
| 异步任务 | Solid Queue 跑在 Puma 内；现有 job 5 个；定时任务在 config/recurring.yml | config/deploy.yml、config/recurring.yml |
| 可复用 | AdminAccess 能力、Current.campuse 隔离、caxlsx 导出类、FlashDetails、McpCall 审计、SentryScrubber 脱敏 | 见 §10 |

结论：业务数据（学员 / 家长 / 班级 / 年级主任）够用，**外部身份、消息落库、拉取管道三块全缺**。

---

## 3. 选型

| 方案 | 能拿到什么 | 家长侧要求 | 合规 / 成本 | 结论 |
|---|---|---|---|---|
| 会话内容存档 | 年级主任与家长的单聊 / 群聊全文（含撤回） | 家长用微信即可，但需同意 | 企业认证 + 按人年许可 + 双方同意 | **主方案** |
| 系统内手动登记 | 年级主任自己填的沟通要点 | 无 | 低；依赖自觉，覆盖率不可控 | **兜底，P0 先上线** |
| 客户联系 external_userid | 老师用企微加家长微信后的会话 | 微信即可 | 主动单聊受「群发助手」频率限制，不适合高频 | 备选（存档拿不到家校会话时） |
| 群机器人 Webhook | 群消息广播 | 无 | 零身份、零回调 | 不做（无法按学员归档） |

### 决策记录

- **D1 消息表只存 school_id，不硬塞 campus**：一条会话可能涉及跨校区家长；台账按学员的 campus 过滤，避免同一会话被拆成多份。
- **D2 家长绑定人工确认**：先出「待绑定清单」，不自动写库。
- **D3 主路径必须用官方 SDK 解密**：纯 Ruby 解密只作应急兜底（算法随公钥版本变化，官方不承诺）。
- **D4 第一版不下载媒体**：只存 sdkfileid + 占位，降低存储与隐私风险。
- **D5 同步频率优先**：腾讯侧拉取窗口很短（实践反馈约 3 天，官方未给固定值），必须高频拉取 + 滞后告警。

---

## 4. 前置验证（P1，必须实测）

目标：用最小成本确认「能不能拿到家校会话」，再决定是否投入 P2。

1. 准备一个**测试**企业微信（不要直接用生产主体），完成企业认证。
2. 后台开通「会话内容存档」并购买最小许可；配置可信 IP、上传测试 RSA 公钥（2048bit，PKCS1）；记录 Secret 与 publickey_ver。
3. 存档范围勾选单聊 + 群聊，并勾选「与微信客户的对话」；把 1 名测试年级主任加入存档成员，确认其在企微客户端点了同意。
4. 让该年级主任用企微与 1 位家长（微信）单聊 3 条；另建一个含 2 位家长的群聊发 2 条；期间撤回 1 条、发 1 张图片。
5. 用官方 SDK 跑 GetChatData(seq=0)，解密后逐条核对：
   - 家长消息是否出现？from / to 的 id 是 userid 还是 external_userid？
   - 家校家长与客户联系 external_userid 是否同一命名空间？
   - 撤回消息的 action、图片消息的 msgtype / sdkfileid 形态；群聊 roomid 与成员列表。
6. 记录结论，回填 §6 / 附录 A 的字段映射表。

**判定**：只要能拿到「年级主任 ↔ 家长」的双向文本，P2 成立。**拿不到**则走分支：

- **分支 A**：改为「老师用企微加家长微信（客户联系）」的会话存档；
- **分支 B**：只做手动台账（P0），企微仅作为年级主任的填报入口（工作台 H5）。

---

## 5. 总体架构

    定时(5min) → WecomSyncJob(每 school)
                    ↓
              Wecom::SdkClient (FFI)  --GetChatData(seq,≤1000)-->  企微
                    ↓ 密文
              Wecom::MessageDecoder (RSA PKCS1 + SDK DecryptData)
                    ↓ 明文 JSON
              Wecom::Ingest (unique msgid / 事务推进游标)
                    ↓
        wecom_messages / participants / conversations
                    ↓
        CommunicationLedger → 台账列表 / 学员时间线 / xlsx 导出

| 组件 | 职责 | 位置建议 |
|---|---|---|
| Wecom::SdkClient | FFI 绑定官方 .so：Init / GetChatData / DecryptData / GetMediaData / FreeSdk | app/services/wecom/sdk_client.rb |
| Wecom::MessageDecoder | 解密随机密钥 + 解密消息 + 字段归一化 | app/services/wecom/message_decoder.rb |
| WecomSyncJob | 按 school 拉取、解密、幂等落库、推进游标 | app/jobs/wecom_sync_job.rb |
| Wecom::Ingest | 事务化写 conversations / messages / participants | app/services/wecom/ingest.rb |
| Wecom::ContactMatcher | 手机号归一化 + 匹配 + 待绑定 | app/services/wecom/contact_matcher.rb |
| CommunicationLedger | 台账查询（学员聚合、时间线、筛选） | app/models（普通 Ruby 类，仿 StatementReport） |
| CommunicationLedgerSheet | xlsx 导出 | app/models（caxlsx，仿 StatementSheet） |

---

## 6. 数据模型

### 6.1 表总览

| 表 | 用途 | 关键唯一键 |
|---|---|---|
| wecom_integrations | 每学校一份接入配置 | school_id |
| wecom_sync_cursors | 每学校 seq 游标 | school_id |
| wecom_sync_runs | 同步批次记录（状态 / 错误） | — |
| wecom_members | User ↔ 企微 userid | (school_id, wecom_userid) |
| wecom_contacts | 外部联系人（家长） | (school_id, external_userid) |
| wecom_contact_bindings | 联系人 ↔ Guardian | (contact_id, guardian_id) |
| wecom_conversations | 会话（单聊 / 群聊） | (school_id, chat_key) |
| wecom_messages | 消息 | (school_id, msgid) |
| wecom_message_participants | 消息 ↔ 人 / 学员 | (message_id, side, wecom_id) |
| wecom_view_logs | 查看全文 / 导出审计 | — |
| communication_notes | 人工补录 / 跟进（P0） | — |

### 6.2 关键字段

- **wecom_integrations**：school_id、corp_id、msgaudit_secret（encrypts）、public_key_ver、private_key_pem（encrypts）、enabled、sync_interval_minutes（默认 5）、retention_days（默认 365）、last_synced_at、last_error。secret 与私钥用 ActiveRecord encrypts，主密钥来自 credentials 的 active_record_encryption；DB 只存密文，明文不入仓、不进日志。
- **wecom_members**：school_id、wecom_userid、name、department_ids（JSON）、status、user_id（可空）、consented_at。
- **wecom_contacts**：school_id、external_userid、name、type、phone、phone_normalized、source（家校 / 客户联系）、raw（JSON）。
- **wecom_contact_bindings**：contact_id、guardian_id、student_id（冗余便于查询）、match_type（suggested / manual）、bound_by_id、bound_at。
- **wecom_conversations**：school_id、chat_key、kind（single / group）、roomid、name、member_ids（JSON）、first_message_at、last_message_at。单聊没有 roomid，chat_key 由「内部成员 + external 联系人」排序后哈希。
- **wecom_messages**：school_id、conversation_id、msgid、seq（bigint）、action、from_type（internal / external / system）、from_wecom_id、from_name、to_wecom_ids（JSON）、msgtype、sent_at、content_text、raw（JSON）、media_status（none / pending / skipped / failed）、ingested_at。
- **wecom_message_participants**：message_id、side、wecom_id、user_id、guardian_id、student_id。
- **wecom_view_logs**：user_id、student_id、action（view_content / export）、scope（JSON）、ip、created_at。
- **communication_notes**（P0）：student_id、campuse_id、semester_id、author_id、happened_at、channel（wechat / phone / meeting / other）、summary、follow_up_state（none / pending / done）、follow_up_at。

索引要点：

- messages：(school_id, seq)、(conversation_id, sent_at)、(school_id, sent_at)。
- participants：(student_id, message_id)、(guardian_id)、(message_id)。
- contacts：(school_id, phone_normalized)。

### 6.3 校区归属口径

- 消息只存 school_id，不存 campus_id。
- 台账按学员的 campus 过滤：participants.student_id → students.campuse_id。
- 群聊里同时有多个校区学员时，同一消息在每个学员的时间线各出现一次，但只入库一次。

### 6.4 保留与清理

- 本地默认保留 365 天（学校可配），每日凌晨清理过期 messages（级联 participants），保留 conversation 骨架与聚合统计。
- 媒体第一版不落盘；P3 再评估是否存 ActiveStorage。

---

## 7. 身份映射与手机号治理

### 7.1 员工（User ↔ 企微成员）

- 用户管理 → 用户详情新增「企业微信」绑定：输入 wecom userid，或从通讯录同步结果里选择。
- 通讯录同步只生成建议，不自动写 user_id（避免同名错绑）。
- 存档成员未同意时，配置页列出「未同意成员」。

### 7.2 家长（Guardian ↔ external 联系人）

- **归一化**：去空格 / 连字符 / 括号、去 86 / +86 前缀、11 位手机号校验；新增 guardians.phone_normalized（迁移回填），不改原 phone。
- **匹配**：同校区内 phone_normalized 相等 → 生成建议绑定；一个 external_userid 可对应多条 guardian（家长有多个孩子），台账按学员各自呈现。
- **未匹配** → 「待绑定清单」（学员 / 家长 / 手机号 / 最近出现时间），管理员或年级主任确认。
- **换号**：旧绑定保留历史，新联系人重新匹配；提供解绑 / 重绑，写审计。

### 7.3 边界

- 家长未加企微或未同意 → 显示「未建档 / 未同意」，不计入沟通。
- 老师用个人微信沟通 → 采不到，台账提示「暂无企微记录，可手动补录」。

---

## 8. 同步与解密

### 8.1 SDK

- 官方只提供 C SDK（Linux x86_64 / arm）。Ruby 侧用 **ffi** gem 加载 vendored libWeWorkFinanceSdk.so（v4），镜像内设置 LD_LIBRARY_PATH。
- 版本要 pin 住；SDK v4 与旧版 ABI 不完全兼容，升级必须重跑契约测试。
- 应急兜底：纯 Ruby 实现 RSA PKCS1 + AES-256-CBC（附录 B），需用官方样例校验，不作为长期路径。

### 8.2 拉取

- GetChatData(seq, limit ≤ 1000)；首次 seq=0，之后用上次返回的最大 seq。
- 单次 job 最多 N 页（建议 20 页 ≈ 2 万条），未追平则下一轮继续，避免长时间占用 worker。
- 接口限 4000 次/分钟，正常 5 分钟一轮远低于上限。

### 8.3 幂等

- unique(school_id, msgid)；insert_all(unique_by:) 或查到即跳过。
- 游标只在整批落库成功后推进（同一事务），避免「游标前进但消息没落库」。

### 8.4 解密与归一化

- encrypt_random_key → base64 decode → 对应版本的 RSA 私钥 PKCS1 解密 → 随机密钥。
- 随机密钥 + encrypt_chat_msg → SDK DecryptData → 明文 JSON。
- 归一化：from / tolist / roomid / msgtime / msgtype / action；文本类（text / markdown / quote / link / chatrecord）抽 content_text；媒体类只存 sdkfileid + 占位。
- 未知 msgtype：存 raw，content_text 记为「[暂不支持的类型]」。

### 8.5 失败处理

- **单条失败**（解密 / 解析异常）：存密文元数据 + 标记 failed，不阻塞整批。
- **整批失败**（许可 / IP 白名单 / Secret / 公钥版本）：记录 wecom_sync_runs.error，配置页红字 + Sentry；游标不动，修复后自动补拉。
- **公钥轮换**：按 publickey_ver 选私钥版本，多版本并存到历史消息过期。

### 8.6 调度与监控

- production recurring：every 5 minutes；配置页提供「立即同步」。
- 监控：最近成功时间、滞后时长、失败条数；滞后 > 1 小时告警。
- 停机超过拉取窗口的数据不可恢复，必须写进运维手册。

---

## 9. 台账与界面

### 9.1 入口与路由

- 侧边栏「学员与教师」组新增「沟通台账」（access.can?(:view_communication_ledger)）。
- /admin/communications（列表）、/admin/communications/:student_id（时间线）、export。

### 9.2 列表（按学员聚合）

- **统计头**：在班学员数、已绑定家长学员数（覆盖率）、近 30 天有沟通学员数、30 天未沟通学员数。
- **行**：学员 / 年级 / 班级 / 年级主任 / 绑定家长数 / 最近沟通时间 / 近 30 天消息数 / 最近一条摘要 / 状态（正常 / 未绑定 / 未同意 / 未沟通）。
- **筛选**：年级、班级、年级主任、日期范围、关键字（只搜 content_text）、仅未沟通、仅未绑定；ransack + kaminari，分页 20/30/50/100。

### 9.3 学员时间线

- 按日期分组，左右两侧区分机构（年级主任）与家长；手机号脱敏。
- 撤回消息灰显「已撤回」；媒体显示「[图片] / [语音]」占位；群聊标记「群聊 · N 人」。
- 空状态区分三种：未绑定 / 未同意 / 真无沟通，并给出下一步（去绑定 / 手动补录）。

### 9.4 口径

- **学期**：默认当前学期在班学员，可切历史学期（看当时的在班名单）；沟通时间不受学期限制，跨学期记录都进时间线。
- **覆盖率**：已绑定家长的在班学员 ÷ 在班学员。
- **未沟通**：近 N 天（默认 30）既无企微消息也无手动记录。

### 9.5 导出

- CommunicationLedgerSheet：Sheet1 学员汇总；Sheet2 消息明细（时间 / 学员 / 家长 / 年级主任 / 方向 / 类型 / 内容）。
- 导出写 wecom_view_logs（操作人、筛选条件、条数）；文件名带校区与日期。

### 9.6 手机端

- P0 先提供手机端手动补录（年级主任在 /m 里记一条），复用现有 /m 布局与权限。
- P3 再补只读时间线（学员详情里看最近沟通）。

---

## 10. 权限与合规

### 10.1 能力

| 能力 | 角色 |
|---|---|
| view_communication_ledger | admin / manager / grade_director |
| manage_wecom_integration | admin |
| export_communication_ledger | admin / manager |

若学校要求「摘要可见、全文另授权」，再加 view_communication_content 做二级门禁；默认不做，减少复杂度。

### 10.2 数据范围

- **manager / admin**：本校当前校区的学员。
- **年级主任**：授权年级的学员，且**只显示自己作为内部成员的会话**；同年级但自己未参与的会话只显示「有沟通」，不展示内容。
- 跨校区一律 404（沿用 Current.campuse + editable_students）。

### 10.3 同意与告知

- **员工**：上线前书面告知（目的、范围、保存期、查看人）并取得同意；未同意成员在配置页列出。
- **家长**：企微侧会提示；台账对未同意家长显示「未同意存档」，不展示内容。
- 对外文案不得承诺「全部聊天都能看到」。

### 10.4 最小必要与脱敏

- 只存文案与元数据；P0 / P2 不存媒体文件。
- 列表与时间线手机号脱敏；SentryScrubber 的 SENSITIVE_KEY 已含 name / phone / guardian，新增字段确认命中（app/models/sentry_scrubber.rb:8）。
- 日志不打印消息内容与密钥。

### 10.5 审计

- 查看学员时间线、展开全文、导出都写 wecom_view_logs（user / 范围 / 时间 / IP）。
- 导出文件加水印（操作人 + 时间）；保留期与删除遵循学校制度。

---

## 11. 配置与运维

### 11.1 配置页

- 入口：系统设置 → 企业微信对接（admin only）；无学期依赖，需加入 SEMESTER_OPTIONAL_CONTROLLERS（app/controllers/admin_controller.rb:9）。
- 字段：corp_id、Secret（只写，留空不改）、公钥版本、私钥上传、同步开关、间隔、保留天数。
- 操作：测试连接（拉一次 seq / 取存档成员列表）、立即同步、重置游标（危险，二次确认）。
- 状态：已存档成员数、同意成员数、家长绑定覆盖率、最近同步时间 / seq / 滞后。

### 11.2 错误码手册

| 现象 | 常见原因 | 处理 |
|---|---|---|
| 接口拒绝，提示 IP | 可信 IP 未配置（如 60020） | 在企微后台加服务器出口 IP |
| 40001 / 40014 | Secret 失效 | 重新获取并更新配置 |
| 解密失败或乱码 | publickey_ver 与私钥不匹配 | 核对版本，必要时轮换 |
| 无数据但接口成功 | 未开通 / 未购买许可 / 成员未在存档范围 / 成员未同意 | 逐项核对后台 |
| 拉取参数错误 | seq 非法 | 重置游标（确认影响范围） |

具体以企微返回的 errcode / errmsg 为准，排障时记录原始值。

### 11.3 密钥管理

- msgaudit Secret 与私钥：DB 加密存储；部署 secret 注入 encryption keys；不进 git、不进日志、不进 Sentry。
- 私钥轮换：上传新公钥版本 → 双版本并存 → 切换 → 旧版本保留到历史消息过期。

---

## 12. 分期与验收

| 期 | 范围 | 依赖 | 验收 |
|---|---|---|---|
| **P0 台账底座** | communication_notes + 手动补录（桌面 / 手机）+ 学员时间线 + 筛选 + 导出 + 权限 | 无 | 不接企微也能用；年级主任只能看自己的学员 |
| **P1 前置验证** | 测试主体开通协助 + SDK 跑通 + 解密与字段映射验证 | 学校提供测试企微与许可 | 能拿到家校双向文本；否则走分支方案 |
| **P2 存档接入** | 配置页 + 成员 / 家长绑定 + 同步 job + 解密落库 + 自动来源 + 覆盖率 | P1 实测通过 + 企微许可 | 家长消息 5 分钟内出现在时间线；重复拉取不重复入库 |
| **P3 运营增强** | 群聊视图细化、媒体、待跟进提醒、覆盖率报表、手机端只读 | P2 | 按需 |

P2 关键验收用例：

- 重复拉同一 seq 不产生重复行（unique msgid）。
- 单条解密失败不影响后续消息。
- 停机 2 小时后恢复，能补拉窗口内消息。
- 未同意家长的消息不出现，页面显示「未同意」。
- 跨校区家长不串数据。

---

## 13. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| 家校家长会话不在存档范围 | 拿不到家长侧消息 | P1 实测；失败走客户联系或纯手动 |
| 拉取窗口短 + 停机 | 永久丢消息 | 5 分钟同步 + 滞后告警 + 运维手册 |
| 家长 / 员工拒绝存档 | 台账不完整 | 覆盖率透明 + 手动补录兜底 |
| Ruby 无官方 SDK | 集成成本 / 稳定性 | FFI 绑定官方 .so；pin 版本；契约测试 |
| 群聊含其他家长隐私 | 越权可见 | 年级主任只看自己参与的会话；非绑定成员折叠 |
| 许可费用 | 预算 | 只圈年级主任 / 班主任，不全员开通 |
| 员工抵触 | 推行阻力 | 书面告知 + 目的限定 + 查看审计可见 |
| 手机号脏数据 | 错绑 | 归一化 + 人工确认 + 待绑定清单 |

---

## 14. 待确认问题

1. 学校有几个企微主体？是否与 School 一一对应（多校区同一 corp / 多 corp）？
2. 存档成员范围：只年级主任，还是含班主任 / 课程顾问？
3. 台账可见范围：年级主任能否看到同年级其他主任的沟通？
4. 保留期：学校制度要求多久（1 年 / 3 年）？
5. 是否需要「摘要可见、全文二级授权」？
6. 是否允许对存量家长手机号做归一化回填（会改数据）？
7. 群聊是否纳入台账，还是只做单聊？

---

## 15. 学校侧准备清单（可直接转发）

1. 企业微信完成企业认证，确认主体。
2. 管理后台 → 管理工具 → 会话内容存档：开通并购买许可（按人）。
3. 配置可信 IP（服务器出口 IP）；上传 RSA 公钥（2048bit，PKCS1）；记录 Secret 与公钥版本。
4. 设置存档成员（年级主任 / 班主任名单），并通知成员在客户端点同意。
5. 确认存档范围含「与微信客户的对话」；如用家校通讯录，确认家长已加入且为微信用户。
6. 向家长告知沟通记录将按学校制度留存（提供告知文案）。
7. 提供测试账号与 1 位家长配合 P1 验证。

---

## 附录 A 接口与字段

SDK 函数：NewSdk / Init(corpid, secret, cert_path) / GetChatData(seq, limit, ...) / DecryptData(encrypt_key, encrypt_msg) / GetMediaData(sdkfileid) / FreeSdk。

GetChatData 返回：chatdata[{seq, msgid, publickey_ver, encrypt_random_key, encrypt_chat_msg}]。

明文示例（字段随版本略有差异，以 P1 实测为准）：

    {
      "msgid": "...",
      "action": "send",
      "from": "zhangsan",
      "tolist": ["wmXXXX"],
      "roomid": "",
      "msgtime": 1700000000000,
      "msgtype": "text",
      "text": { "content": "..." }
    }

注：from 可能是字符串，也可能是 {type, id, name} 结构；群聊用 roomid。

## 附录 B 解密

1. base64_decode(encrypt_random_key)。
2. 用对应 publickey_ver 的 RSA 私钥按 PKCS1 解密，得到随机密钥。
3. SDK DecryptData(随机密钥, encrypt_chat_msg) → 明文 JSON。

应急纯 Ruby：AES-256-CBC / PKCS7，key = 随机密钥，iv = key 前 16 字节（社区做法，需用官方样例校验，不作为主路径）。

## 附录 C 引用

- 会话内容存档概述：https://developer.work.weixin.qq.com/document/path/91360
- 获取会话内容（SDK）：https://developer.work.weixin.qq.com/document/path/91774
- 现有导出类：app/models/statement_sheet.rb、app/models/attendance_sheet.rb
- 现有审计：app/models/mcp_call.rb；异步运行记录：app/models/grade_director_sync_run.rb
