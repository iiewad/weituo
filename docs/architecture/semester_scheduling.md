# 学期交替排课工作台

固定上下文：**当前学期**（`Current.semester`）为来源学期，其 `related_next_semester` 为目标学期；所有读写只落在 `Current.campuse` 与这两个学期内，不跨校区、不跨其它学期。无下一学期时侧边栏入口不显示，非 `show` 动作重定向回空态页。下一学期班级在被设为当前学期前，其它管理页面（`campuse_writable_klasses` 口径）保持只读——本工作台是其唯一写入口。

## 入口与路由

- 侧边栏「学期交替排课」：仅 `access.can?(:manage_klasses)` 且 `Current.semester&.related_next_semester.present?` 时显示。
- `namespace :admin` 下单数资源：
  - `GET /admin/semester_scheduling` → `show`（工作台，`step=classes|copy|reschedule|placement`）
  - `POST preview_copy` / `POST batch_copy`
  - `POST preview_reschedule` / `POST batch_reschedule`
  - `POST preview_placement` / `POST batch_placement`
  - `PATCH update_threshold`
- 控制器：`Admin::SemesterSchedulingController < AdminController`，视图在 `app/views/admin/semester_scheduling/`（`show` + `_class_pool` / `_copy_step` / `_copy_preview` / `_reschedule_step` / `_reschedule_preview` / `_placement_step` / `_placement_preview`）。

## 权限

| 能力 | 动作 | 说明 |
| --- | --- | --- |
| `manage_klasses` | `show`、`preview_reschedule`、`batch_reschedule` | 可见班级范围受 `visible_klasses` 限制 |
| `manage_klasses` + `copy_klass` | `preview_copy`、`batch_copy` | 年级主任另需 `owns_klass?` 与 `klass_genre_allowed?`，越权班级在预览中拒绝并给出原因 |
| `view_reservations` + `generate_reservation_classes` | `preview_placement`、`batch_placement` | 预留范围受 `visible_reservations` 限制 |
| `manage_reserve_setting` | `update_threshold` | 年级主任无此能力，阈值只读；默认 50，整数 0..100 |

- 跨校区 / 跨学期 / 越权的班级、教室、时段、预留 id 均通过当前上下文 scope 查询，查不到时返回 `404`（`head :not_found`）或拒绝，不返回名称。
- 所有写操作只写目标学期（下一学期）；不修改当前学期（来源）数据。

## 迁移与模型

- 唯一迁移 `db/migrate/20261214230000_add_reserve_rate_threshold_to_campuses.rb`：`campuses.reserve_rate_threshold`（integer，默认 50，非空）。
- `Campuse` 校验 `reserve_rate_threshold` 为 0..100 整数；不改 `reserve_min_attendances`。
- `ScheduleConflict` 提供 `same_day_possible?` / `slot_overlap?` / `between?`，供冲突判断复用。

## 服务（`app/services/semester_scheduling/`）

- `RateQuery`：班级池与预留率预览口径。分母为来源学期（当前学期）在班人数（active `KlassStudent`）；分子为目标学期同科目预留去重人数；零在班班级预留率 0% 且不参与可复制/达标判断；阈值比较用原始比例 `>=` 阈值；可按年级 / 科目 / 班型 / 期段 / 教师 / 达标状态筛选。
- `ConflictChecker`：班级级冲突（教师 / 教室）与学员冲突判断，返回带 `type` / `type_label` / `detail_label` 的冲突对象。
- `CopyService`：
  - `build_plan(source_ids:, student_scope:, unified:, overrides:, override_conflicts:)` 生成预览（不写库）与拒绝原因；
  - `execute(plan)` 整批单事务：业务性跳过（如年级不符、时段冲突）不回滚，班级级校验失败或异常整批回滚；
  - 支持新建复制班、已复制班的增量补充（幂等：已入班不重复，仅补新预留）、`student_scope = all|paid`、统一字段覆盖、每班覆盖、序号冲突预检；
  - 不复制历史课次与考勤；预留回填为「已生成」并指向新班。
- `RescheduleService`：
  - 只更新 `time_slot_id` / `classroom_id` / `day_type` 三个字段，不调用既有 `update`；不自动调用 `courses#sync_calendar`，不改已开课次 `start_date`，不动历史考勤；
  - 学员冲突为硬拦截（含反向检查：重排后其它班学员与原班/新班互斥），`override_conflicts` 不能覆盖；
  - 教师 / 教室冲突覆盖全部期段，默认拦截，勾选「已知晓，仍然保存」后允许执行；
  - 预览给出未开课次 / 已开课次统计与 `day_type` 影响说明。
- `PlacementService`：
  - 仅处理当前学期来源班的 pending（待分班）预留；
  - 默认展示未达标学员；可切换达标学员；目标只能为下一学期（目标学期）新建班（可设置年级 / 科目 / 班型 / 期段 / 教师 / 教室 / 时段 / 上课日 / 课次）或已复制班，不能选择任意其它班；
  - 年级不符、时段冲突、已生成等跳过并保持 pending；教师 / 教室冲突默认拦截，可勾选覆盖；
  - 班级级失败整批回滚，`UnauthorizedGenre` 单独提示。

## Ahoy 审计事件

- 新事件：「批量复制班级」「批量重排」「安置预留学员」「保存预留率阈值」。
- 保留既有单班事件：「复制班级」「补充预留学员」「预留生成班级」「预留加入班级」不变。
- 事件属性含来源 / 目标班级 id、成功 / 跳过 / 冲突 / 失败计数、统一字段与每班覆盖、`override_conflicts` 及冲突明细、`channel` 等；不新增审计表。

## 边界与非目标

- 不改单班 `copy_create` 的既有校验、行为与测试；不改 `batch_enroll` 行为、文案与测试。
- 不改报表 `reserve_rate` 口径、不调用 `GradeReport`、不改 `reserve_min_attendances`。
- 不加 `(source_semester_klass_id, semester_id)` 唯一索引，不加新表 / 审计表 / 索引。
- 不做跨校区 / 跨学校复制或安置；不复制历史考勤；不提供手机端 `/m`；不做全局实时锁；不改校历录入入口。
- 单班复制仍可沿用既有入口；本工作台只是批量/交替场景的新入口。
