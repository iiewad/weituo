# 统计报表、预留与特殊学员排除

`AGENTS.md` 架构速览的展开。

## 班级预留报表（StatementReport）

- `Admin::StatisticsReportsController#statement_report` 构建 `StatementReport`
  （app/models 里的 plain Ruby 类，不是 AR 模型），经 `Semester#related_*` scope 计算每班
  预留/未预留人数、预留率与名单；`StatementSheet` 导出 xlsx
  （报表与菜单名「班级预留报表」，新增/拓科 指标已移除）。

## 预留（Reservation）

- `reserve`（班级考勤页预留抽屉）按 `mode` 分三种处理方式，三种方式都只对 `related_next_semester` 的 `in` 学员操作、
  且刻意**不**改学员年级：
  - `reserve`（默认，仅登记预留）：只写 `Reservation`：student + 目标学期 + grade + subject + genre + 可选 teacher +
    源学期与源班级；`source_semester_id` 直接落库，源班级被删也不丢源学期；每 学员/学期/科目 唯一。
    已排入下学期同科目班级的预留（`semester_klass_id` 存在）自动跳过。
  - `join`（加入下学期已有班级）：选择下学期同科目、目标年级范围内可见班级，写/更新预留后经
    `PlacementService.enroll` 加入该班，回填预留的 `semester_klass_id` 并标记为已进班；学员年级与班级不一致时跳过并保留待分班预留。
  - `create`（直接开设下学期新班级）：按目标年级 / 班型 / 教师 / 阶段校验授权与教师带课权限，
    经 `PlacementService.create_klass_for` 在下学期建班（课次取年级科目配置、序号自动、归属自动）并 `enroll`；
    没有学员处于目标年级时不建空班，混合年级中不匹配的学员跳过并保留待分班预留。
  - 直接进班（`join` / `create`）与批量进班一样在 `reservations` 表留存记录：成功入班的预留回写
    `semester_klass_id`，在预留表「已进班」分组（内部状态 `generated`）展示；未入班的保留待分班 `pending`。
  - 手动入班也回填预留：经 `Student#join_klass` 的开班 / 编辑班级加学员、粘贴名单、转班等入口，进入同目标学期同科目班级后，
    对应待分班预留同步回写 `semester_klass_id` 与班级教师（仅在班状态触发；不同学期 / 科目与已进班预留不受影响），
    不再停留在待分班。
  - 入班时的时段冲突、同学期同科目重复加入与预留表批量进班同口径（一并加入并提醒）；写入失败事务回滚。
- 年度升年级批次（阶段 5）：`GradePromotion` 模型 + `Admin::GradePromotionsController`（`/admin/grade_promotion`，
  能力 `manage_semesters`）。7 月 1 日起 admin/manager「预览 → 确认执行」：按年级 +1 映射升级在册学员
  （最高/无映射年级原地不动、可勾选留级），执行写 `grade_promotions` 批次（campuse × 学年唯一，学年幂等）
  与 `SemesterAuditLog` `grade_promotion` 事件；recurring 里的 `StudentGradePromotionJob` 调度已移除，
  Job 仅作兼容保留、不再改动数据。结学期检查在批次未执行且下学期班级/预留存在年级不符时给出
  `promotion_not_run` 需确认项（不阻断）并链接升年级页。并发双击加固：`run!` 撞 campuse×学年唯一约束
  （RecordNotUnique / 唯一性校验）时事务整体回滚、幂等返回对端已执行批次，审计只写一次，其他错误照抛。
- 下学期意向与新学员预登记（阶段 5 P1）：`student_intentions` 表（student × 目标学期 × 科目 唯一，
  `intention` ∈ pending / continue / discontinue，记 `source_semester` 与 `updated_by`），模型
  `StudentIntention` + `StudentIntentionService`（`upsert` / `convert` / `pre_register`，窗口固定为
  当前学期 × `related_next_semester`，切学期后旧意向只读）。路由 `Admin::StudentIntentionsController`
  （`POST /admin/student_intentions/upsert|pre_register`、`POST /admin/student_intentions/:id/convert`，
  能力 `manage_students` + 学员按授权年级过滤）。「转预留」仅续报可转，目标年级 = 来源班级年级 + 1
  （与学员现年级不符按「学员当前年级为 X，与目标年级 Y 不一致；如为留级学员，请先确认学员年级，
  或在目标年级班级页登记预留。」拦截），生成的预留沿用来源班级班型、`semester_klass` 留空待分班；
  「预登记」仅限当前学期未入班学员按校区科目直接建下学期待分班预留（`source_semester_klass` 为空，
  不进本学期名单与统计；已入班学员后端拒绝「该学员当前学期已入班，请通过下学期意向转预留。」），
  与班级 `reserve` 同表同口径。入口：预留表页头「新学员预登记」链接仅 `can?(:manage_students)` 渲染
  （预留表本身只需 `view_reservations`）；跟进页行内「预登记下学期」label 打开详情抽屉预登记区块
  （`@pre_register_available`）。在班学员列表「下学期意向」列/筛选与详情抽屉
  「下学期意向 / 下学期预登记」区块由 `Admin::StudentsController` 注入。注意：`convert` 里对
  `intention.student` 需 `reload`（`GradePromotion.run!` 走 `update_all`，belongs_to 校验缓存的旧对象年级是陈的）。
- `Admin::ReservationsController#index` 把面向下学期的每条预留按「一人一行」列出
  （ransack 筛选：学员姓名、源班级、目标 年级/科目/班型/教师 的 `_in` 谓词，外加 `status` 参数
  pending / generated / all，其中 generated 在页面标记为「已进班」）。
  页面默认 `status=pending`（顶部「待分班」状态卡高亮），状态卡链接显式携带 `status=all|pending|generated`。
- 批量删除：`DELETE /admin/reservations/batch_destroy`（`reservation_ids[]`）仅超级管理员可用，
  可删除所选待分班与已进班预留（不清理班级报名），沿用学期可写校验并保留列表筛选。
- `generate` 按组操作（学期 / 年级 / 科目 / 班型 / 阶段 / 教师 同组——无教师的预留自成一组），
  班主任取 `teacher_id` 参数（必填），每组建一个班（阶段沿用源班级），经 `Student#join_klass` 进班，
  回写 `reservations.semester_klass` 并回填 `teacher`。
- **学员年级与班级年级一致才可进班**：`Student#join_klass` 没有年级不匹配的逃生口（旧
  `allow_grade_mismatch` kwarg 已删），generate / batch_enroll 只进已升到目标年级的学员
  （升级走「升年级」页的年度批次，或对单个学员手动改年级）；未升级的预留被跳过、保持 pending，
  整组无人升级则不建空班——提示会告知先升级。
- 统一口径：预留 = 统计学期在班、且下一学期同科目班上课达到 `campuses.reserve_min_attendances` 的学员，
  按人去重；下一学期未报/未达标不计入预留。班级页头有「预留设置 · 最少上课」按校区查看/调整该值
  （`PATCH /admin/semester_klasses/update_reserve_setting`）。
- `copy` / `copy_create` 把班级复制到其他学期。

## 统计报表页结构

- `Admin::StatisticsReportsController` 服务端两页签（`TABS = overview/class`，默认 overview 显示「统计总表」，
  非法值回退 overview）共用 `semester_id` 筛选，`tab`/`q` 在链接与表单间保留。
- 统计总表把目标 Excel 的六区块做成二级子页签（默认汇总；`section` 参数走白名单 `SECTIONS` 保留状态，
  非法值回退 summary；见 `_section_tabs` + `_detail_section` / `_summary_section` / `_category_section` /
  `_person_list` partial），一次只渲染一个区块，统计卡与口径说明常驻。
- `index` 只加载当前页签的报表（overview=`StatisticsReport` 提供六区块数据，class=`StatementReport`；
  `GradeReport` 仅供导出附加表）；`export` 仍加载全部生成 10 Sheet；`semester_id=all` 时统计总表/班级预留
  回落到当前学期；class 页签保留年级/科目/教师/班型筛选。
- `StatisticsSheet` 通过 `StatementSheet#add_to_workbook` / `GradeReportSheet#add_to_workbook` 把
  「班级预留报表」「班级预留学员明细」「新增拓科回流报表」「新增拓科回流学员明细」追加到导出总表
  （共 10 Sheet；全部学期时前六个 Sheet 与班级预留按当前学期、新增拓科回流覆盖全部学期）。
- 统计总表口径：基数 / 实际预留 / 预留率按「科次」（人-科，`StatisticsReport#student_subject_pairs`，
  同一学员同一科目跨一期/二期只算一次）；新增按人数（姓名 + 年级去重）；
  纯新 / 拓科 / 回流按分类学期（统计学期的下一学期，无则回落统计学期，
  `StatisticsReport#classification_semester`）统计，排除名单仍按统计学期生效；
  占新增比例 = 该类人数 ÷ 新增总人数，占当季比例 = 该类人数 ÷ 分类学期在读人数
  （`StatisticsReport#semester_active_count`）。
- `GradeReport` / `GradeReportSheet`（plain Ruby in app/models）口径：新增 = 任何更早学期无报名；
  回流 = 上学期无报名但更早有过（间隔一个及以上学期也算）；拓科 = 上学期在班且本学期科目集合含至少一门
  上学期没修过的科目（续读原科目或整体换科目都算，口径已确认）；
  报名 = `KlassStudent.active` 且 `status: "in"`；年级生源列表加载全校区年级，行限定 `allowed_grade_ids`。

## 特殊学员排除（StudentExclusion）

- `/admin/student_exclusions`，学员级、**按学期**的排除记录，状态 `pending` / `approved` / `rejected` /
  `revoked`；同一学员同一学期最多一条 pending/approved（模型校验 + `active_semester_id` /
  `active_student_id` 虚拟生成列联合唯一索引），不同学期可分别排除。
- 排除记录绑定发起时的 `Current.semester`；排除原因为 ActionText 富文本（`has_rich_text :reason`，
  存储于 `action_text_rich_texts`，依赖 ActiveStorage 表，编辑器 Trix，列表预览 `to_plain_text`）。
- 年级主任只能对自己当前学期管理的学员发起（`GradeDirectorAssignment.for_students`）；
  admin/manager 发起即 approved（写全 reviewed_by/reviewed_at）；manager/admin 审批与撤销。
- `AdminAccess` 能力：`view_student_exclusions`（三角色）、`request_student_exclusion`（grade_director +
  manager + admin）、`review_student_exclusion`（manager + admin）。
- `StatementReport` / `GradeReport` 默认 `apply_exclusions: true`，按行/学期把 approved 学员从
  `active_ids` / `cohort_ids` 剔除（`GradeReport` 支持 `exclusion_semester_id`，概览的分类学期也按统计学期
  名单剔除），只影响该学期；`StatisticsReport`、导出自动继承；班级管理页的预留率显式
  `apply_exclusions: false` 保持真实在班口径。
- 统计报表页头展示当前统计学期的「已排除 N 人」抽屉；学员详情（桌面与手机端）按学期列出全部排除记录；
  预留表与运营页面不受影响。
