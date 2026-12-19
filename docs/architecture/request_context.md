# 请求上下文与数据范围

`AGENTS.md` 架构速览的展开：`Current` 上下文、semester 守卫与三类班级 scope。

## Current 上下文

- `AdminController#set_current_context` 填充 `Current.campuse`、`Current.school`、`Current.semester`
  （ActiveSupport::CurrentAttributes）。
- 校区来自 session；学期永远取校区的 `semesters.current` 标记（无标记时由 `Semester.effective_current`
  回落到最小 `seq` 的学期，与模型回调一致；数据库唯一索引保证每校区至多一个 current），
  因此只随 学期管理 的「设为当前」变化——没有 session 学期，也没有导航栏/手机端学期切换器
  （导航栏 chip 只展示；`/m` 只保留校区切换）。
- 只有校区切换走 `Admin::CampusesController#switch_thread_campuse`。

## semester 守卫

- `AdminController#require_semester_context` 守护没有学期的校区：`Current.semester` 为 nil 时，
  依赖学期的页面把 admin 重定向到 学期管理（manager 回工作台），而不是在 `Current.semester.id` 上 500。
- 无需学期即可工作的控制器列在 `SEMESTER_OPTIONAL_CONTROLLERS`。

## 班级 scope 三件套

- `AdminController#campuse_semester_klasses`：列表页默认范围（当前校区 + **当前学期** + 授权年级；
  年级主任共享其授权年级内的全部班级——`grade_director_id` 只是归属标签/审计值，不再限制可见性，
  `visible_klasses` 是共享过滤器；删除班级（`Admin::SemesterKlassesController#destroy`）与硬删学员
  （`Admin::KlassStudentsController#purge_batch`）仅超级管理员可执行（`AdminAccess#admin?`）。
- `campuse_klasses`：同样的校区/年级过滤但跨全部学期，支撑按 id 直达的页面
  （班级详情、课次、考勤、进班），其他学期的班级可直接打开。
- 变更类操作走 `campuse_writable_klasses`（同过滤，限制 `semester.seq <= Current.semester.seq`）：
  历史学期可补录/更正，未来学期的班级在其被标为当前前只读（404）。
  例外：开班（`SemesterKlassesController#create` 与开班抽屉）放行当前学期的下一学期
  （`Current.semester.related_next_semester`），可在当前学期提前开下学期班级；班级详情预留抽屉
  （`SemesterKlassesController#reserve` 的 `join` / `create` 分支）也直接写下学期已有班级或新建下学期班级。
  更晚的未来学期仍拒绝。

## 页面级学期筛选

- 班级列表有自己的学期筛选（`q[semester_id_eq]`，默认当前学期）。
- 预留表固定为 当前学期→下学期（`Current.semester.related_next_semester`，没有学期选择器）。
- 统计报表已有学期筛选。

## 视图耦合

- 视图也直接读取这些 scope（`app/views/admin/` 下的 hidden field 与筛选表单）——
  改动 scope 时视图与控制器要一起检查。
