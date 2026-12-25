# 请求上下文与数据范围

`AGENTS.md` 架构速览的展开：`Current` 上下文、semester 守卫与三类班级 scope。

## Current 上下文

- `AdminController#set_current_context` 填充 `Current.campuse`、`Current.school`、`Current.semester`
  （ActiveSupport::CurrentAttributes）。
- 校区来自 session；学期永远取校区的 `semesters.current` 标记（无标记时由 `Semester.effective_current`
  回落到最小 `seq` 的学期，与模型回调一致；数据库唯一索引保证每校区至多一个 current），
  因此只随「切换到下学期」（`SemesterSwitchService`，见下）与超级管理员的「退回当前学期」变化
  ——没有 session 学期，也没有导航栏/手机端学期切换器
  （导航栏 chip 只展示；`/m` 只保留校区切换）。
- 只有校区切换走 `Admin::CampusesController#switch_thread_campuse`。

## semester 守卫

- `AdminController#require_semester_context` 守护没有学期的校区：`Current.semester` 为 nil 时，
  依赖学期的页面把 admin 重定向到 学期管理（manager 回工作台），而不是在 `Current.semester.id` 上 500。
- 无需学期即可工作的控制器列在 `SEMESTER_OPTIONAL_CONTROLLERS`。

## 班级 scope 三件套

- `AdminController#campuse_semester_klasses`：列表页默认范围（当前校区 + **当前学期** + 授权年级；
  年级主任共享其授权年级内的全部班级与操作（跨班型、不看归属）——`grade_director_id` 只是归属标签/审计值，不再限制可见性，
  `visible_klasses` 是共享过滤器；当前学期删除班级与硬删学员（`Admin::KlassStudentsController#purge_batch`）
  仅超级管理员可执行（`AdminAccess#admin?`）；下学期准备班可由授权年级内的年级主任或管理员 / 经理删除「无学员且未开课」的班。
- `campuse_klasses`：同样的校区/年级过滤但跨全部学期，支撑按 id 直达的页面
  （班级详情、课次、考勤、进班），其他学期的班级可直接打开。
- 变更类操作按学期状态走 `SemesterWritePolicy`（`app/services/semester_write_policy.rb`，
  状态由 seq 与校区 `effective_current` 实时推导，不依赖 `Current`，也不落库）：
  - `current`（当前学期）：唯一可执行运营类写入（开班、开课、考勤、成绩、删除班级等）。
  - `historical`（seq < 当前）：锁定为历史学期，一律只读；班级删除、校区/学期删除均被拒
    （文案「该学期为历史学期，已锁定只读；如需更正请联系超级管理员临时解锁。」）。
    阶段 4 的**更正通道**（requirement `:correction`）例外：超级管理员临时解锁有效期内
    （`semesters.unlocked_at` + `Semester::UNLOCK_TTL` 2 小时，到期在首次读取时惰性落定并写
    自动 relock 审计）放行白名单更正写——考勤、成绩后台修正/导入、名单增删/退课/转出、补课、
    班级排课字段与课次设置、排除审批、沟通记录；删除学期/班级、硬删、批量删除、改学期
    seq/current/类型、改班级结构字段、历史考试设当前、平板写入仍拒绝
    （解锁期被拒文案「临时解锁仅用于更正，不支持删除学期、班级或学员。」）。
    解锁期内每条更正规格化写入 `SemesterAuditLog`（event `corrected_write`，含对象/动作/关键前后值）。
  - `preparing`（当前学期的 `related_next_semester`）：准备类白名单可写——开班、复制入下学期
    （来源可为当前或历史学期）、预留、校历、年级科目配置，加上阶段 3 的**班级排课调整**
    （编辑/批量编辑的教师、默认教室、时段、上课日、序号；已有学员的班在模型校验与编辑/批量编辑中
    均拒绝年级/阶段/科目/班型/课次数改动，尚无学员的空班可完整编辑班级信息；已有执行记录的班
    批量编辑整行禁用；当前学期同样按有学员锁定结构字段执行）与**预分班名单增删**；
    准备通道只放行**尚无执行记录的班**（`SemesterKlass#execution_recorded?`：
    已开课课次、考勤/补课或本班学员本学期成绩任一存在即视为已执行——回退保留数据的下学期班据此
    只读，防借准备态改动教学记录）；加入/移出/恢复仅限无执行记录的班，退课/转出/硬删除仍运营限定；
    「无学员且未开课、无考勤成绩」的准备班可由授权年级内的年级主任或管理员 / 经理删除。执行类写入（开课、考勤、成绩等）拒绝，
    文案按需求区分：运营类「下学期尚处于准备阶段…请在设为当前学期后操作」、
    准备类「下学期仅支持准备类操作（…排课调整与预分班名单），不能执行该操作」。
  - `future`（更晚的学期）：只读（「该学期为更晚的未来学期，暂不可操作；请先启用紧邻的下学期」）。
- `AdminController#campuse_writable_klasses` 收紧为仅当前学期的班级；违规写入统一抛
  `SemesterWritePolicy::Denied`，由 `handle_semester_write_denied` 转成中文 alert 重定向
  （不再 404，也不回落到当前学期）；按 id 直达入口用 `find_operational_klass!` /
  `ensure_operational_semester!` / `ensure_preparable_semester!` 守护，准备白名单另有两个通道：
  `find_prep_editable_klass!`（排课类编辑与课次设置，下学期仅限无执行记录的班，解锁后的历史学期放行）与
  `find_roster_editable_klass!`（名单增删，下学期仅限无执行记录的班，命中执行记录时给专属文案；
  解锁后的历史学期不限开课状态）；更正通道另有 `find_correction_klass!` /
  `ensure_correction_semester!` 与统一审计入口 `log_corrected_write`。
  解锁/重锁走 `Admin::SemesterUnlocksController`（仅超管，`unlock_for_correction!` /
  `relock!` 在 `Semester` 模型上，审计 event `unlock` / `relock`）。
- 例外：开班（`SemesterKlassesController#create` 与开班抽屉）与复制入班放行 `preparing` 学期；
  班级详情预留抽屉（`reserve` 的 `join` / `create` 分支）同样按准备类口径放行下学期。
  复制来源不再限当前学期：`copy` 抽屉 / `copy_create` / 复制视图允许 `current` 与 `historical`
  来源（历史是只读参照），目标固定为当前学期的紧邻下学期；`preparing` / `future` 来源明确拒绝。
  学员「入学学期」只能选当前学期或下学期（`student_scope_valid?`），但保持原值不变仍可保存
  （历史学员不被锁死）。
- 模型级破坏性守护：`Semester#destroy`（当前学期与有业务数据的学期不可删）、
  `Campuse#destroy`（有学期/业务数据不可删）、`Exam#activate!`（仅当前学期考试可设为进行中）。
- `/score_entry` 平板端只展示、只接受当前学期考试的录入，历史/下学期考试即使占用
  `ExamGradeCurrent` 指针也不开放。

## 当前学期切换（SemesterSwitchService）

- 唯一切换通道：学期管理 →「切换到下学期」→ 确认页（`Admin::SemesterSwitchesController#new`）
  → 提交（`#create`）。`Admin::SemestersController#create/update` 一律拒绝改动 `current` 标记。
- 目标仅允许当前学期的 `related_next_semester`（紧邻下学期）；更早（历史）或更晚（跨学期）
  都在 `target_invalid_result` 阻断，不回退。
- 结学期检查 `check(campuse, target, acknowledged:)` 分三组：
  - `block`：目标学期未配置年级科目；目标非法；确认项未全部勾选（`missing_ack`）。
  - `confirm`：旧学期未开课课次、未点名考勤（status normal 且无 marked_by）、逐考试未录人数、
    待审批排除；新学期待分班预留、校历缺失/不完整、班级缺教师/教室/时段、归档教师、名单年级不符。
    须逐项勾选（视图 checkbox `required`，服务端二次核对）。
  - `notice`：自动关闭的旧学期当前考试指针、新学期已设当前考试、空名单班、无归属班、
    预留未升年级、旧学期遗留 pending 预留（随归档只读保留）。
- `switch!` 事务：校区行 `with_lock` 内再校验紧邻 → 删除旧学期考试的 `ExamGradeCurrent`
  → `target.update!(current: true)`（模型回调清除旧标记）→ 写 `SemesterAuditLog`（event `switch`，
  details 含旧学期只读计数、关闭指针数、带入的待分班预留数）。pending 预留不删不迁。
- 回退：仅超级管理员（`access.admin?`），仅退到 `related_previous_semester` 一步，必填原因并写
  event `rollback` 审计；被退学期数据保留不删，有数据须勾选 `confirm_data`。
- 预留表新增「当前学期待处理」：主视图横幅提示目标为当前学期的 pending 预留数，
  `admin_reservations_path(view: "carryover")` 列出这批记录（切换后原「下学期」登记变为当前学期）。

## 页面级学期筛选

- 班级列表有自己的学期筛选（`q[semester_id_eq]`，默认当前学期）。
- 预留表固定为 当前学期→下学期（`Current.semester.related_next_semester`，没有学期选择器）；
  另有 `view=carryover` 视图列出目标为当前学期的待分班预留。
- 统计报表已有学期筛选。

## 视图耦合

- 视图也直接读取这些 scope（`app/views/admin/` 下的 hidden field 与筛选表单）——
  改动 scope 时视图与控制器要一起检查。
