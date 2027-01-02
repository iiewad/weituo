# 考勤状态机、转班与跨班补课

`AGENTS.md` 架构速览的展开。操作员视角的入班/转出/转回/退课/移出 walkthrough 在
`docs/attendance_operations/README.md`，本文件记录实现约束。

## Attendance 状态机（aasm）

- `Attendance` 共 8 个状态，事件：`mark_absent` / `mark_personal_leave` / `mark_sick_leave` /
  `mark_filled` / `mark_quit` / `mark_transfer`。
- 补课销假（`mark_filled`）可登记 `attendances.makeup_at`（由补课日期 + 校区配置的 `TimeSlot` 起始时间经 `TimeSlot.makeup_at` 拼出）与 `remark` 备注；
  `Admin::AttendancesController#mark` 在 `status=filled` 时保存这两项，改为其它状态时清空；
  未填写时间时展示退回到课次日期 + 时段（`Attendance#makeup_time_label`）。
- `mark_quit` 与 `mark_transfer` 都会更新 `KlassStudent`（`in` / `out` / `transfer`），学员仍留在班级列表里。
- `mark_quit` 级联到之后已开课的课次；`mark_transfer` 只给之后已开课的**缺口**课次补 `transfer`——
  已有真实考勤（normal / absent / leave / filled / quit）一律保留。
- `transfer_in`（转入）是只读状态，仅由转班动作 `update!(status:)` 或 `Course#start!` 写入——
  自动生成行（课次早于 `KlassStudent.transfer_in_seq`）不声明任何 aasm 转入事件，只允许 `mark_transfer`
  转出（反向转班可能让学员从一节「转入」课离开目标班，那节课本就没在那里上过）；
  对其调用任何其它 `mark_*!` 都会抛 `AASM::InvalidTransition`。

## 转班（KlassTransfer）

- `KlassTransfer#call` 把选定的源课次本身标为 `transfer`（转出点）并在其上记 `transfer_target_klass_id`；
  被覆盖的真实状态快照进 `attendances.status_before_transfer`，供反向路径恢复。
- 只有源班之后已开课的**缺口**课次也标 `transfer`；已有真实考勤永不覆盖。
- 目标班入班课次与源班转出课次同序号对齐：`join_course_seq_for` = `min(source seq, target last seq)`，
  即 源班第 4 课转出 ⇒ 目标班第 1-3 课为 `transfer_in`、第 4 课起正常。
- 反向转班优先按快照恢复真实状态（normal / absent / leave / filled / quit），包括入班课次及之后的课，
  不会用 `transfer_in` 盖掉学员实际上过课的考勤。
- `Admin::AttendancesController#transfer` 保留为单学员端点，委托 `KlassTransfer`：
  把学员经 `Student#join_klass(..., transfer_from: @sk)` 进同校区/同学期/同年级的目标班；
  目标班已有未开课课次时按对齐课次进班，目标班全已结课时可用最后一课（已结束班级仍可作转班目标）。
- 目标班入班课次之前已开课的课标只读 `transfer_in`（`Student#mark_transferred_in_attendances`），
  不搬运源班考勤——源班保留自己的真实考勤，反向转班同样保留原班真实考勤
  （只有缺口/quit/transfer 行变 `transfer_in`）。
- `KlassStudent.transfer_source_klass_id` / `transfer_in_seq` 记录最近一次转入来源班与入班课次，
  驱动目标班的逐格「转入」明细。

## 退课 / 移出 / 撤销

- 批量端点：`Admin::KlassStudentsController#quit_batch` / `#transfer_batch` 与 `remove_batch` 并列，
  收 `ids[]`（KlassStudent ids）、`course_id`、`target_semester_klass_id`；`KlassTransfer`（app/models）
  与单学员转班共用逻辑。手机端退课仍在状态面板里，没有勾选 UI 与转班路由。
- 移出学员是对 `KlassStudent` 归档（`archived_at`）而非删除，考勤历史保留；班级页可恢复被移出的报名。
- `KlassStudent#reinstate!`（班级页底部「撤销」）是退课后回到班级的唯一途径——撤销当前这段连续的
  **quit**；考勤浮层不再提供「重新加入」。转班是终态：要回原班需从目标班再转出去——
  守卫允许 `transfer` 状态的报名，`join_klass(..., reinstate: true)` 把它翻回 `in`。

## 考勤矩阵 UI 与性能约束

- 考勤格只做单格状态（缺课 / 请假 / 补课 / 恢复正常）；手标 转入/转出 入口与 退课/转出 按钮已移除——
  不动报名的单格修改会扭曲统计报表口径，退课/转出是报名级操作。
- 矩阵格本身只渲染状态徽标；点开格子从 `Admin::AttendancesController#card`
  （`GET /admin/semester_klasses/:semester_klass_id/courses/:course_id/attendances/:id/card`）拉操作卡，
  填进整表共用的唯一浮层（`attendance_card_controller.js`）——**不要给每格预渲染卡片**，
  满班（30 人 × 16 课次）会输出 1000+ 表单、>1 MB HTML。
- 桌面班级页在考勤表勾选学员后用工具栏 btn-group 【移出 / 转出 / 退课】
  （`attendance_select_controller.js` + `transfer_drawer_controller.js`）；
  转出抽屉经 `attendance-select#openTransfer` → `transfer_drawer_controller#prepare` 打开，
  任一选中学员已在班的目标班会被隐藏。
- 班级详情支持 `?view=scores` 成绩表视图：复用考勤矩阵的学员信息格（`_student_cell.html.erb`）、
  姓名搜索与矩阵样式，行是班级学员，列是覆盖本班年级且为本班科目配置了 `ExamFullScore` 的 `weekly`
  周测（按创建时间）；格子只读展示该科原始分（徽标悬停含满分 / 折算 / 日校排名，未录为 `—`），
  工具条只保留「考勤表 / 成绩表」切换与搜索，不渲染勾选列、考勤控制器与操作卡 / 弹窗；
  表头考试名链接到该场成绩明细并带 `klass_id` 筛选。查询按考试与学员批量预加载，不随行 / 列数增长。
- `Admin::AttendancesController#mark` 按 `"mark_#{params[:status]}!"` 派发。
- 操作卡里的「补课销假」不直接提交：`attendance-card#openMakeupFilled` 打开共享弹窗
  `_makeup_filled_modal.html.erb` 选择补课日期（默认当天）与校区上课时段（默认本节课时段）并填备注，确认后才 `PUT mark?status=filled`；
  考勤格「补」标记展示短日期时间与备注，悬停 title 与操作卡显示完整信息。
- 已 `filled` 的考勤在操作卡里提供「修改补课信息」：同一弹窗按已存 `makeup_at` 匹配时段并回填日期 / 时段 / `remark`，
  `mark` 检测到已是 `filled` 时跳过 `mark_filled!` 状态迁移，直接更新这两项并记「补课信息修改」审计。

## 跨班补课（MakeupAttendance）

- `makeup_attendances` 表：补课班 + 课次 + 学员 + 原班课次 + 可选 `makeup_at`（补课日期 + 校区时段）与 `remark` 备注，同一课次唯一；在同年级 / 同科目（可跨班型）的
  另一个班登记补课，但**不写该班报名**。多个候选源班时优先取原班同序号课次已缺课 / 事假 / 病假者，再按 `semester_klass_id` 确定性取一个。补课时间未填写时展示退回到补课课次日期 + 时段。
- 入口是补课班考勤表**课次列**的「＋」：先选课次，再选原班同序号课次已标 `absent` / `personal_leave` /
  `sick_leave` 的在班学员；源班考勤不改动。
- 补课班考勤表与 `AttendanceSheet` 导出多一行「补课 · 来自 X 班」，对应课次显示「补」并展示补课日期时间与备注
  （登记弹窗「已登记补课」列表、原班「外补」悬停 / 浮层同样展示）；
  源班对应课次保留原状态，但考勤格与导出显示「外补」标记（`MakeupAttendance#source_course_id` 关联）
  且不计原班出勤；外补格不能改考勤（`Admin::AttendancesController#mark` 会拒绝），
  但可在格子浮层里直接取消补课记录，取消后恢复可操作。
- 补课记录不计入补课班在班人数与预留率，可在登记弹窗里删除（不改原班考勤）。
