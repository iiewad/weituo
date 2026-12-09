# MCP 自助排课可行性方案

> 范围：以「当前学期预留表 → 下学期班级 + 课次（日期 / 时段 / 教室）」为对象，评估通过 MCP 让 AI 自助完成排课的可行性。
> 依据：现有模型（Reservation / SemesterKlass / Course / Teacher / Semester）、预留生成流程、MCP 只读工具集。
> 补充前提：排课涉及上课时段与教室，因此冲突判断按「日期 + 时段 + 资源」三维进行。

---

## 1. 结论

**可行，但不能一步到位。** 建议按「只读参谋 → 草案落地 → 自动执行」三段推进：

| 阶段 | 能力 | 改动量 | 风险 |
|---|---|---|---|
| L1 只读参谋 | AI 读取预留分组、教师、课时、学期节奏、时段与教室，输出分班与课表方案文本 | 小（补字段 + 4 个读工具） | 低，不动业务数据 |
| L2 草案落地 | 方案写入 scheduling_plans，人工确认后由后台 job 生成班级与课次（日期/时段/教室） | 中（新表 + 4 个写工具 + job） | 中，可回滚（草案与正式数据分离） |
| L3 全自动 | 一次调用直接生成班级和完整课表 | 大 | 高，不建议 |

**决定可行性的不是 MCP，而是四个数据缺口：**

1. **没有「排课日期」与「已开课」的区分**——Course#start_date 一旦有值就算已开课，Course#start! 还会给每个在班学员建考勤（app/models/course.rb:4）。直接写 start_date 等于提前开课并生成考勤，不能用来预排课。
2. **没有学期日历**——semesters 只有 name / seq / current，没有起止日期、没有季节类型（寒暑/春秋）、没有节奏（每天/每周）。
3. **没有教师跨校区身份与班型资质**——teachers 表 belongs_to :campuse 且 belongs_to :subject，一名教师只能属于一个校区一个科目；没有「可带哪些班型」。
4. **没有时段与教室**——Course 只有 seq + start_date，系统里完全没有时间、教室、容量概念，冲突检测无从谈起。

加上时段与教室后，排课本质是一个**三维资源分配问题**：同一日期下，一位教师只能占一个时段，一间教室只能排一个班。寒暑集中上课时，这个约束最紧。

---

## 2. 现状盘点（代码事实）

### 2.1 预留数据
- Reservation：student / semester / subject / grade / genre / teacher(可选) / source_semester_klass；唯一键 (student, semester, subject)。
- 分组键 Reservation#group_key = [semester, grade, subject, genre, phase, teacher]（app/models/reservation.rb:69），与生成班级的分组口径一致，排课可直接复用。
- 教师为空的分组在生成时单独成组，由 teacher_id 参数补人（Admin::ReservationsController#generate）。
- **预留只覆盖「续班生」**，不含新生；排课不能只按预留算班数，需允许人工追加名额。

### 2.2 班级与课次
- SemesterKlass 业务键：semester + phase + grade + subject + genre + seq，after_create 自动建 times 个 Course（app/models/semester_klass.rb:63）。
- times 来自 GradeSubject#times，缺省 16（Admin::ReservationsController#configured_times）。
- Course 仅 seq + start_date；批量开课 start_through 用「首节日期 + 间隔天数（默认 7）」线性推算（app/controllers/admin/courses_controller.rb:23）。
- 开课必须按 seq 顺序，不能跳课（Course#previous_courses_started?）。
- **没有星期、时段、教室、班级容量任何字段。**

### 2.3 教师
- Teacher：name / phone / subject_id / campuse_id / archived_at，唯一性只靠导入时 find_or_initialize_by(name, subject, campuse)。
- 工作量已有口径：get_teacher_workload（班级数 / 去重学员 / 课次进度），排课时可直接作为带班均衡依据。
- **没有**：跨校区身份、班型资质、可用时间。

### 2.4 学期
- Semester：name / seq / current，每校区唯一 current，related_next_semester 按 seq + 1。
- **没有**：起止日期、寒暑/春秋标识、上课节奏。

### 2.5 MCP 侧
- 38 个工具全部只读（docs/mcp_usage.md），无写工具；McpApi::Server::INSTRUCTIONS 明确「只读接口」。
- 令牌绑定「账号 + 单校区」，权限由 AdminAccess 能力推导；McpController 无状态、60 次/分钟限流、mcp_calls 审计 90 天。
- 写工具需要新增：能力校验、幂等键、审计字段、令牌读写范围，不能直接复用现有只读语义。

---

## 3. 需求拆解

排课 = **分班（谁和谁一个班）** + **排期（哪几天上）** + **排时空（哪个时段的哪间教室）** + **排人（谁教）**：

| 维度 | 寒假 / 暑假 | 春季 / 秋季 |
|---|---|---|
| 节奏 | 连续每天（可含每 6 天休 1 天） | 每周一次（间隔 7 天） |
| 单期课次 | 少而密（如 10–15 次） | 多而疏（如 16 次，约 4 个月（扣除假期更长）） |
| 周几约束 | 基本不受约束（按日期序列滚动） | 固定星期几 + 固定时段 + 固定教室 |
| 冲突粒度 | 日期 + 时段（同一教师一天可上多节，按时段占位） | 日期 + 时段（同一教师一天可上多节，同一时段唯一） |
| 资源瓶颈 | **教室数 × 时段数 = 每日并行班数上限** | 相对宽松，可按固定星期错峰 |
| 关键约束 | 教师档期、教室容量、休息日、是否撞其它校区 | 学期起止、法定假期、公立学校考试周 |

由此得出三条业务规则：

1. **节奏参数化**：寒暑 interval_days = 1（配休息日），春秋 interval_days = 7（固定星期几自然保持）。
2. **冲突按时间区间判断，不按 slot id**：不同校区的时段字典可以不同（甲校区「上午一」8:00–10:00，乙校区「第一段」8:30–10:30），跨校区教师冲突必须比较实际起止时间的重叠。
3. **寒暑先算容量再分班**：每日并行班数 = 可用教室数 × 可用时段数，分班数超过这个上限时排不进去，方案必须在分班阶段就暴露，而不是排到一半失败。

---

## 4. 目标数据模型（最小增量）

### 4.1 学期日历
semesters 增加：

| 字段 | 说明 |
|---|---|
| season | spring / autumn / summer / winter（枚举） |
| starts_on / ends_on | 学期起止日期 |
| cadence | daily / weekly |
| rest_weekdays | JSON，寒暑连排时的休息日（如 [0] 表示周日不上） |
| daily_slot_limit | 可选，寒暑每天最多排几个时段 |

节奏可由 season 推导，但**建议显式存字段**：同一季节也可能改成「隔天上课」，不要让业务规则藏在名字里。

### 4.2 排课日期与开课分离（关键）
courses 增加：

- planned_date（排课日期，可空）
- time_slot_id（可空，按班级默认带出）
- room_id（可空，按班级默认带出）

约定：**planned_date 只表示计划，start_date 仍然只在真正开课时写入**。班级页展示排课日期/时段/教室，开课弹窗默认带上 planned_date；start! 逻辑、考勤、报表、导出、手机端一律不受影响。

SemesterKlass 增加默认排课属性：default_weekday（1–7，春秋使用；寒暑可为空）、default_time_slot_id、default_room_id。创建课次时把默认值写进 courses，单节课可单独覆盖（调课、换教室、补课）。

### 4.3 时段与教室（本次新增的核心）
- time_slots：campuse_id / name（如「上午一」「下午二」）/ starts_at / ends_at / position / archived_at。**必须存真实起止时间**，跨校区冲突比较用。
- rooms：campuse_id / name / capacity / archived_at。教室容量参与分班上限：单班人数 <= min(默认班容, 教室容量)。
- 校区容量视图：可用时段数 × 可用教室数 = 寒暑期每日并行上限；工具直接返回这个数。

### 4.4 教师跨校区与班型资质
推荐 **「教师档案 + 校区任职」两层**：

- 新增 teacher_people（姓名，跨校区唯一身份），teachers 增加 teacher_person_id。
- 跨校区上课 = 在目标校区再建一条 teachers 行（沿用该校区科目字典），指向同一 teacher_person；只复制任职关系，不复制业务数据。
- 工作量、冲突检测按 teacher_person_id 聚合，能看到「张老师本周在两个校区共 9 节课、每天最多 4 节」。
- teachers 增加 genre_codes（JSON，如 ["TG","JY","XZ"]）表示可带班型；为空表示不限制（兼容存量数据）。
- teachers 增加 max_courses_per_day（可空，空则用校区默认），campuses 增加 default_max_courses_per_day 与 min_transit_minutes；用于日课量上限与跨校区通勤校验。
- 可选：teacher_availabilities（teacher_person_id + weekday + time_slot_id）表示固定不可用时间，一期可先不做，靠已排课检测。

**跨校区是否同日跑多个校区，是一个必须确认的业务选择，两种模式的成本不同：**

| 模式 | 规则 | 实现代价 |
|---|---|---|
| A. 同日不跨校区（推荐默认） | 一位教师一天只在一个校区上课，跨校区排在不同日期 | 小：教师占用按「人 + 日期」判断即可，无需通勤计算 |
| B. 同日可跨校区 | 上午甲校区、下午乙校区，需保证两节之间留足通勤 | 大：需要校区间通勤时长、时段真实起止时间，冲突判断变成「时段 + 通勤间隔」 |

一期建议按 A 设计并保留开关（campuses.allow_multi_campus_per_day，默认关闭）；确认客户确实需要同日跨校区后，再启用 B 并补通勤矩阵。

### 4.5 排课草案
新增两张表，草案与正式数据隔离：

- scheduling_plans：campuse_id / semester_id / status(draft/approved/applied/failed) / params(json) / created_by_id / applied_at / error_message
- scheduling_plan_items：plan_id / grade_id / subject_id / genre / phase / teacher_id / 人数或学员名单 / times / weekday / time_slot_id / room_id / planned_start_on / interval_days / rest_weekdays

草案只写这两张表；apply 时再落 SemesterKlass + KlassStudent + Course(planned_date/time_slot/room)，失败整单回滚。

### 4.6 班级容量
新增 campuses.default_class_capacity（默认 30）或按 grade_subject 配置。**当前系统没有任何容量概念**，而「预留 47 人、拆几个班」完全取决于它；最终单班人数还要再受教室容量限制。

---

## 5. MCP 工具设计

### 5.1 只读（L1，可直接在现有框架加）
| 工具 | 作用 |
|---|---|
| get_scheduling_context | 学期日历、GradeSubject 课时、班容、时段字典、教室列表与容量、每日并行上限、教师资质与工作量、预留管道汇总 |
| get_reservation_groups | 按 group_key 聚合的待分班人数、已生成人数，附带建议班数（ceil(人数 / 有效班容)） |
| get_resource_conflicts | 输入日期区间，返回教师（跨校区按 teacher_person 聚合）、教室、学员三类占用：日期 + 时段 + 起止时间 + 校区 + 班名；不返回其它校区的学员信息 |
| simulate_schedule | 纯计算：给定分组、教师、起止日、节奏、时段与教室池，返回每个班每节课的（日期、时段、教室、教师）、冲突清单、教室容量溢出、时段/教室不足；不落库，供 AI 反复试算 |

### 5.2 写入（L2，新增语义）
| 工具 | 作用 | 约束 |
|---|---|---|
| create_scheduling_plan | 写入草案（含每班的 weekday/slot/room） | 需 generate_reservation_classes + manage_klasses；仅 admin 令牌可写 |
| update_scheduling_plan_item | 改教师 / 时段 / 教室 / 起止日 / 班数 / 名单 | 仅 draft 状态 |
| apply_scheduling_plan | 提交后台 job 落库 | 幂等键 plan_id；approved 才能执行；同一 plan 只能成功一次 |
| get_scheduling_plan | 查看状态、课表网格与失败原因 | 只读 |

### 5.3 写工具的硬性设计（不可省）
1. **两段式**：AI 只能 create + update，apply 必须由人在网页点确认，或令牌显式带 write:apply 范围；默认令牌仍然只读。
2. **幂等**：apply 以 plan_id 为幂等键；已生成的预留记录跳过（reservations.semester_klass_id 已存在），避免重复建班。
3. **后台执行**：apply 只入队 ApplySchedulingPlanJob（Solid Queue），请求立即返回 plan_id + queued；批量建班 + 建课次 + 报名是典型批量副作用，不能同步跑。
4. **审计**：mcp_calls 增加 write 标记与 plan_id；scheduling_plans 记录 created_by / applied_at / error_message。
5. **预检**：班级业务键冲突、学员年级不一致、教师科目/班型资质、教师同日同时段跨校区冲突、教室同日同时段冲突、教室容量 < 班人数、课次日期越界。
6. **落库后唯一性**：apply 完成前对 (room_id, planned_date, time_slot_id) 与 (teacher_person_id, planned_date, 时间区间) 做事务内二次校验，防止两个 plan 并发排同一间教室。

---

## 6. 排课算法（可落地的规则集）

输入：目标学期（season/cadence/starts_on/ends_on/rest_weekdays）、预留分组、GradeSubject.times、班容、时段字典、教室（容量）、教师（科目 + 班型资质 + 工作量 + 已占用）。

1. **容量校验（寒暑必做）**：每日并行上限 = 可用教室数 × 可用时段数；若 总班数 / 上课天数 > 每日并行上限，直接返回「教室/时段不足」并给出缺口数。
2. **分班**：按 group_key 取人数 n；班数 = ceil(n / 有效班容)，有效班容 = min(默认班容, 可用教室最大容量)；seq 用 SemesterKlass.next_seq（自动跳过含 4 的序号）。
3. **排人**：优先用预留指定教师；否则在「同科目 + 有班型资质 + 该时段无课 + 当日未达课量上限」的教师中，按工作量（学员数/班级数）最少分配；跨校区教师可参与，同一时段只能落一个校区，但同一天可以排多节（受每日上限与通勤间隔约束）。
4. **排时空**：
   - 春秋：先给每班分配固定 weekday + time_slot + room，整学期沿用；时段按教师、教室的周占用表贪心分配，冲突则换时段/教室/教师。
   - 寒暑：按「每日时段轮转表」分配——每班在每节课占一个（时段, 教室）格；教师与教室在该格唯一；同班不必固定在同一个时段（但固定更稳，可配置）。
   - 休息日 / 假期：跳过该日，课次顺延，总课次不变。
5. **冲突判定**：
   - 教师硬冲突：同一 teacher_person，同一日期，时间区间重叠（跨校区比较真实起止时间）。
   - 教室硬冲突：同一 room，同一日期，时间区间重叠。
   - 学员硬冲突：同一学员同一时间区间出现在两个班（跨科目撞课；同科目通常已被 group_key 排除）。
   - 软冲突（只警告）：同教师当日课量超过上限、教室容量接近上限、跨校区通勤间隔不足（如上一节 10:00 结束、下一节 10:30 在另一校区开始）。
6. **缺口输出**：教师不足、资质缺失、课时与 GradeSubject.times 不一致、教室容量不足、时段不足，全部进 warnings[]，仍可出草案。

---

## 7. 分期路线

### P0：只读参谋（不动业务数据）
- semesters 加日历字段；teachers 加 genre_codes、teacher_person_id；新增 time_slots、rooms 两张字典表（后台可维护）。
- 上线 4 个只读工具；AI 输出「分 N 个班、每班 M 人、教师 X、星期/时段/教室、日期表」的方案，人工按现有页面操作。
- 验证点：时段与教室字典是否齐全、每日并行上限是否够用、班容默认值、教师资质数据完整度。

### P1：草案落地
- scheduling_plans / scheduling_plan_items + courses.planned_date/time_slot_id/room_id + ApplySchedulingPlanJob。
- create / update / get / apply 四个工具，默认令牌仍只读，新增 write:scheduling 范围，仅 admin 可申请。
- 网页增加草案列表与「确认执行」，与 AI 共用同一份数据。
- 验证点：apply 后课表与草案逐格一致；重复 apply 不重复建班；考勤/报表口径不变；教室与教师无双重占用。

### P2：多方案比较（暂缓）
- 一次生成 2–3 个方案（教师均衡 / 教室紧凑 / 学员来源集中）供选。
- 自动把 planned_date 推进为开课（仍建议人工点）。

---

## 8. 关键风险与需业务确认的决策点

1. **预排课 vs 开课的语义**：不做 planned_date 分离，就没有可行的预排课；硬前提。
2. **班容与教室容量**：系统当前完全没有容量概念，需要业务给默认值，并确认教室是否按容量分级（大班/小班）。
3. **时段字典口径**：每天几段、每段多长、是否所有校区统一；跨校区冲突依赖真实起止时间，字典不统一也能算，但方案可读性会差。
4. **寒暑「每天」的口径**：是否固定周日休、是否连上 6 天、是否有统一校历与假期表。
5. **春秋「每周」**：7 天是否从学期首周起算；遇法定假期是顺延一周还是并入下一节。
6. **同一教师每日课量与通勤**：一天多节是常态（常见 3–6 节），需要确认每日上限、两节之间最小休息间隔。
7. **跨校区教师是否一天跑多个校区**：如果会，一天最多跑几个、校区间至少留多少通勤时间；如果不会，按「一人一天只在一个校区」简化排课。这一项直接决定采用模式 A 还是模式 B（见 4.4），建议先按 A 上线。
8. **跨校区权限边界**：MCP 令牌绑定单校区，冲突检测必须跨校区读同一 teacher_person 的占用；建议只返回「有课/无课 + 校区 + 班名 + 时间」，并写 mcp_calls 审计。
9. **预留 ≠ 全部生源**：新生、转班生不在预留表，方案需预留名额余量。
10. **教师资质冷启动**：genre_codes 为空按「不限」会掩盖数据缺失，建议方案里显式标注「资质未配置」。
11. **时段/教室引入后的展示面**：班级页、手机端考勤页、考勤导出、学员课表 MCP 工具都需要显示日期+时段+教室；这是纯展示增量，不改变状态机，但要一次性统一样式与文案。

---

## 9. 一句话总结

预留分组口径（group_key）和教师工作量口径已经能支撑「怎么分班、谁来带」；加上时段与教室后，真正要补的是**学期日历、预排课日期字段、教师跨校区身份与班型资质、时段/教室字典与容量**，并把 MCP 从只读扩成「只读参谋 → 草案 → 人工确认执行」。寒暑假的核心风险是教室×时段容量，春秋的核心风险是固定星期与假期顺延，两者共用同一套排课模型和冲突判定（日期 + 时间区间 + 资源唯一）。