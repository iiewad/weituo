# 域模型与校区基础配置

本文件是 `AGENTS.md` 架构速览的展开，记录域模型与基础配置的完整实现约束。

## 域链条

`School`（登录/分组壳 — 只维护 `campuses` 与 `user_campuses` 授权，无业务数据）
→ `Campuse`（校区 — **完全数据隔离**：semesters、grades、subjects、grade-subject configs、klasses、students、teachers、day schools 全部按校区）
→ `Semester`（按校区，`seq` 排序）
→ `SemesterKlass`（班级）→ `Course`（课次）→ `Attendance`（每课次 × 每个 `KlassStudent` 一条）。

### Semester

- `current` 是 `semesters.current` 上的**校区级标记**：数据库用 STORED 生成列 `current_campuse_id`
  （仅 current 行非 NULL）上的唯一索引保证每校区至多一个 current；切换 / 回退当前学期在 `before_save` 里锁校区行
  先清其余再写自身，`after_save` / `after_destroy` 兜底保证有学期时有 current（最小 `seq` 接替）。
  当前标记只能经 `SemesterSwitchService.switch!`（紧邻下学期 + 结学期检查）或
  `rollback!`（仅超级管理员，退一步）改动，学期管理表单不再直接提交 `current`；操作写 `SemesterAuditLog`。
- 阶段 4 临时解锁更正：`unlocked_at` / `unlock_reason` / `unlock_actor_id` 记录历史学期的有效解锁
  （`Semester#correction_unlocked?` 按 `UNLOCK_TTL`（2 小时）实时判定，无队列后端，到期在首次
  读取时 `settle_expired_unlock!` 惰性落定并写自动 relock 审计；relock 审计 details 记 `expires_at`（到期时间）
  与 `settled_at`（落定时间，手动重锁同样记录））；解锁 / 重锁 / 解锁期更正写
  均以 `unlock` / `relock` / `corrected_write` 事件写 `SemesterAuditLog`。
- 读取场景（请求上下文、MCP、校历、管理人默认学期等）统一走 `Semester.effective_current(campuse_id)`：
  优先 current 标记，脏数据无标记时回落到最小 `seq` 学期（`Semester.current` 仍只查标记）。
- 学期管理页禁止删除当前学期（需先切换到下学期）与历史学期（`Semester#ensure_destroyable`，
  「历史学期已锁定，不能删除。」，如需更正走超级管理员）；准备中 / 未来学期删除会级联删除其班级/课次/考勤、
  校历、年级科目、考试与成绩、预留、特殊学员排除、沟通记录，并把 `students.in_semester_id` 置空。
- 学员 `in_semester`（入学学期）新值只能指向当前学期或紧邻下学期（准备类口径，`student_scope_valid?`）；
  保持原值不变始终可保存，历史学员不会被锁死；表单选项同样过滤。
- `history` 与 `related_next_semester` / `related_previous_semester` / `related_history_semesters` 都按 `seq` 排序。

### SemesterKlass（班级）

- 组成：semester + phase + grade + subject + genre + seq；每学期分 一阶段 / 二阶段，同一 genre+seq
  可在两个阶段重复出现，`name` 带 一期 / 二期 前缀。
- `created_by_id` 只作创建人审计；班级归属（年级主任 / 管理员，按 grade + genre 授权槽位经 `GradeDirectorClassOwnership.owner_for` 选出）记录在
  `grade_director_id`（仅为归属标签 / 审计值，不限制同年级跨班型操作；改年级或班型时按目标槽位重算，见 access_control.md）。
- `after_create` 按 `times` 自动建课次。
- 班级总览视图（班级管理列表 `?edit=overview`，`Admin::SemesterKlassesController#index` 的 `@overview_view`；
  与 `edit=1` 批量编辑、`edit=copy` 复制视图并列，模板 `_overview.html.erb`）：
  复用列表筛选（`klass_search_params` / `set_klass_filter_options`）与 `_index_filter` 筛选栏（隐藏 `edit` 保留视图），
  按科目（`position, code, name`）→ 班型（超常 / 兴趣 / 创新 / 精英 / 提高）分组，同组按 `display_order_key`
  （阶段 / 序号）排序，展示班级名、教师、上课时段（周末学期含上课日 + 默认时段）、在班总人数与
  `status = in` 的在班学员名单；重复比对由 `overview_duplicates_controller.js` 在浏览器按用户勾选的
  班级范围即时计算：默认不选、至少勾选 2 个班后启用，同一学员出现在所选班级中的 2 个及以上班级
  即视为重复（不再限定跨科目 / 班型），未选班级不参与；名单中高亮、悬停列出所选范围内同时就读的班级，
  页头显示重复人数与范围提示，存在重复学员的班级卡片上提供「高亮」开关（切换该卡片的
  `data-overview-highlight`）；筛选或重新进入总览后选择状态重置。

### 管理人口径（`Student#grade_director` / `GradeDirectorAssignment`）

管理人完全动态计算，不写库：

- 只看当前学期 `status: "in"` 的报名，最高班型胜出（提高 < 精英 < 创新 < 兴趣 < 超常）；
  退课/转出按班型逐级下降，最高班型没有授权主任则无管理人。
- 当前学期全部退课时，由该学期最高班型的 **history**（退课前）决定；archived/移出 行永不参与。
- 当前学期没有任何报名的学员，沿用最近一个有报名记录的学期的管理人（空学期跳过，未来学期忽略）。
- 完全无报名的学员回退到录入人（`students.created_by_id`，create/quick-create/import/手机端建档写入），
  前提是该用户仍持有学员所在年级的管理授权。

### 重名学员合并（`StudentMerge` / `StudentMergeService`）

- 合并只允许**同校区 + 同年级 + 同名**的未删除在册学员（`Student#deleted?` 为假），保留方 `target`、被合并方 `source` 不能相同；已被合并过的 `source` 不能再次合并，也不能作为保留方。
- `student_merges` 记录保留方、被合并方、操作人与合并摘要（`details` JSON：补全字段标签、迁移数量、推荐关系处理、监护人说明）；`source_student_id` 唯一，`campuse_id + created_at` 建索引。不新增 `students.merged_into_id`，合并后 `source` 仍以原 `name_seq` 软删除（保留原重名序号），`Student#merge_as_source` / `#merged?` 判定已合并。
- 入口：侧边栏「重名检查」（`Admin::DuplicateStudentsController#index`，`access.editable_students(Student).active` 范围内 `Student.filter_by_duplicate_names`，同校区 / 同年级重名，不区分在班 / 未入班，按年级 / 姓名 / 序号排序）列表行操作「合并」，以及学员详情抽屉顶部「合并重名档案」（`@merge_candidates_count` 大于 0 时）。进入 `new`（候选列表，排除自身与已合并来源）→ `preview`（字段补全、字段差异、迁移数量、冲突列表）→ `create`（必须勾选 `confirmed`）。`Admin::StudentMergesController` 需要 `manage_students` capability，全部查询限定在 `access.editable_students(Student).active`；列表来源（`from` 为 `duplicates` / `follow_up`，缺省为在班学员管理）与筛选参数通过白名单 `return_params` 跨页面保留，完成后回到原列表。
- 字段规则：保留方已有值不覆盖，仅补全空白字段（电话、生日、性别、日校 / 日校班级、分层、入学学期、住址、备注、录入人）；姓名、年级、校区、重名序号不变。日校只保留保留方原值，保留方日校为空时才复制被合并方日校及日校班级；日校相同时才补全日校班级。
- 迁移记录：`KlassStudent`（含归档，考勤随报名）、`CommunicationNote`、`Guardian`（不去重）、`ExamRecord`（成绩随成绩单）、`MakeupAttendance`、`Reservation`、`StudentExclusion`、`StudentReferral`（`referred_id` / `referrer_id` 双向改挂）。合并前检测唯一约束冲突（报名 `[semester_klass_id, student_id]`、成绩单 `[exam_id, student_id]`、补课 `[course_id, student_id]` 及同课次/在班班级冲突、预留 `[student_id, semester_id, subject_id]`、`pending`/`approved` 排除的 `[student_id, semester_id]` 唯一虚拟列、推荐关系冲突与自荐），有任何冲突即阻止并逐项列出，不自动删除任何记录；`rejected` / `revoked` 排除不阻止。
- 执行：在事务内按 id 排序锁定双方学员行并重新做资格与冲突校验，全部通过后用 `update_all` 将关联记录改挂到保留方（`MakeupAttendance` 保留 `source_semester_klass_id` / `source_course_id`，避免校验回调改写），补全保留方空字段，最后软删除被合并方并写 `StudentMerge`；捕获 `RecordNotUnique` / `Deadlocked` 返回可重试（提示重新预览），`RecordInvalid` 返回失败。校验在锁内、`update_all` 在事务内，确保并发安全。
- 守卫：`Student` 模型校验 `cannot_restore_merged` 禁止恢复已合并来源；`StudentsController` 的 edit / update / restore 对已合并学员分别提示并拦截；列表通过 `StudentMerge.destinations_for` 批量解析链式合并的最终去向（`final_target_for` 跟随多级合并并防环），已合并来源行显示「已合并 → 去向」且隐藏「恢复」；详情抽屉展示合并摘要与去向、保留方抽屉列出合并来源。
- 合并向导与结果展示在 `app/views/admin/student_merges/*`，模式为整页三步流程（非 Turbo 抽屉）；重名检查列表与详情抽屉入口只对有权限的学员显示（列表入口要求 `manage_students`，详情抽屉另要求存在候选）。

### Course / Attendance

- `Course#start!` 为每个在班学员建 Attendance，且拒绝跳序开课（`previous_courses_started?`），
  只能开第一节未开课的课次；按报名状态生成（`in`→normal、`out`→quit、`transfer`→transfer，
  转入学员在 `transfer_in_seq` 之前的后补课时标记只读 `transfer_in`）。
- `Course#reschedule!`（`PATCH /admin/semester_klasses/:semester_klass_id/courses/:id/reschedule`，
  参数 `start_date` / `cascade` / `interval_days`）修改已开课课次日期：默认只改本课次；
  `cascade` 时把其后每个**已开课**课次按「新日期 + 间隔 × 次序」重排（未开课课次与考勤行不动，
  日期不存考勤表）。班级页通过点击课次表头下的日期进入（`course_date_controller.js` + `_course_date_drawer`），
  带顺延范围实时预览。

## 校历（上课日期表）

- `semesters.calendar_type`：`weekend`（春秋，默认）/ `daily`（暑寒，分一期 / 二期）；已有校历条目的学期
  不能切换类型（`Semester#calendar_type_change_without_entries`），页面提示先清空校历。
- `SemesterCalendarEntry`：`semester_id + seq + day_type + date + note`，唯一键
  `(semester_id, seq, day_type)`（迁移里使用短索引名）。`day_type` 取 `saturday` / `sunday` / `phase1` / `phase2`，
  须与学期类型匹配：weekend 学期只存周六班日期与周日班「例外」日期，daily 学期只存一期 / 二期两列日期。
- **不限制同一日期重复**：学校安排里第 12/13 次可以同为一天，录入按原样保存。
- 日期解析（`Semester#calendar_date_for` / `calendar_dates_for`）：weekend 学期周六班取 `saturday` 行；
  周日班取 `sunday` 行，没有则取同次周六 + 1 天——**默认次日只在读取时回退，绝不落库**；
  daily 学期班级 `calendar_day_type` 为 `phase{phase}`（一期班读 `phase1`、二期班读 `phase2`），
  二期不做任何回退——两期日期本就不同，未录入即视为无计划日期。
- `semester_klasses.day_type`（周六班 / 周日班，可空）只对 weekend 学期有意义；暑寒学期解析校历按班级期段
  （`phase`）取列、忽略它，不做跨字段校验，避免学期切换类型后旧班级保存失败。
- `Admin::SemesterCalendarsController`（`require_capability!(:manage_semesters)`，不加入
  `SEMESTER_OPTIONAL_CONTROLLERS`）：单表单整学期保存，只处理提交的 `rows` 范围（缩小行数不删除范围外条目），
  任一日期非法整单回滚；未来学期也可提前维护（开课 / 校正仍受 `campuse_writable_klasses` 限制）。
- 开课接入：`courses#start_through` 带 `use_calendar=1` 时按班级上课日取 `Semester#calendar_dates_for`，
  缺任何一节的日期整批不开；`courses#sync_calendar` 把已开课且有校历日期的课次 `reschedule!` 到校历日期
  （不 cascade、不自动开课；考勤不按日期取数，所以安全）。

## 模型归属与字典

- `Student` / `Teacher` belong to campuse；`Grade` / `Subject` / `GradeSubject` 也是校区级字典
  （`level` / `name` 与 `code` / `name` 校区内唯一）。
- `Campuse` `has_many :semesters/:grades/:subjects/:grade_subjects` 全部 `dependent: :destroy`，删校区即清空。
- `Guardian` 与 `DaySchool` 是支撑表。
- Semester/Grade/Subject/GradeSubject 原属 School，由迁移 20261128120000 迁到 Campuse
  （该迁移清空过全部业务数据——当时应用尚未上线）。

## 学期管理与年级科目矩阵

- 学期管理是独立页面，走顶层 `/admin/semesters`（index/create/update/destroy；`Admin::SemestersController`，
  `manage_semesters` 权限，admin 与 manager 均可管理）；school 嵌套的 semesters 路由已删除，
  school 嵌套只剩 `campuses`。当前学期不能直接删除，需先通过「切换到下学期」推进；
  切换与回退走 `/admin/semester_switch`（`Admin::SemesterSwitchesController`）。
- 删除非当前学期会级联删除其班级/课次/考勤、校历、`GradeSubject`、考试与成绩、reservations、特殊学员排除与
  沟通记录（`dependent: :destroy`），并把 `students.in_semester_id` 置空；页面有不可恢复删除确认。
- `Admin::SchoolsController`（学校管理）只维护学校名与校区——表单已无学期块（`semesters` stimulus 控制器已删）。
- Bootstrap 模式（系统内还没有任何校区）：任何登录用户都被导向学校管理创建第一个校区（自动授 `admin`），
  之后去学期管理建学期。
- `Admin::GradeSubjectsController#index` 渲染 `Current.campuse` + 所选学期（`params[:semester_id]`，
  缺省 `Current.semester`）的年级×科目矩阵；
  `GradeSubject` 带 `campuse_id`、`semester_id`、`times`，校验 grade/subject/semester 同属一个校区。
  `sync` 对当前校区+学期增量建/删组合并更新 `times`（默认班级课次数），已有班级的组合不允许停用。
  班级表单经 `klass_times_controller.js` 用该设置自动填课次。
- `Grade`/`Subject` 字典在同一页管理（`Admin::GradesController` / `Admin::SubjectsController`，
  create/update/destroy 带在用删除保护）；`Subject#position`（排序号）是科目顺序唯一来源——
  `Subject.ordered` = `ORDER BY position, code, name`，驱动平板录入页 / 修正表单 / 成绩列表与导入模板科目列 /
  成绩历史（`StudentExamHistory`）/ Excel 导出。
- 其他按校区校验：学员导入按**当前校区**字典匹配入学学期与年级 `level`（`Student#update_grade` 与
  `GradePromotion` 年度批次同理）、教师科目须在该校区开设、班级学期必须属于同一校区。

## 日校

`Admin::DaySchoolsController` 仅 admin，按 `Current.campuse` 维护 `DaySchool`（`name` 校区内唯一）；
学员导入按名称引用日校，仍有学员的日校不能删除。
