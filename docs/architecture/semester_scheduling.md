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
- 阈值规则配置页：`namespace :admin` 下 `resources :reserve_rate_rules, only: [ :index, :create, :update, :destroy ]`（`Admin::ReserveRateRulesController`，全部动作 `require_capability! :manage_reserve_setting`），挂在「来源学期」维度下，侧边栏教务管理组入口。
- 控制器：`Admin::SemesterSchedulingController < AdminController`，视图在 `app/views/admin/semester_scheduling/`（`show` + `_class_pool` / `_copy_step` / `_copy_preview` / `_reschedule_step` / `_reschedule_preview` / `_placement_step` / `_placement_preview`）。

## 权限

| 能力 | 动作 | 说明 |
| --- | --- | --- |
| `manage_klasses` | `show`、`preview_reschedule`、`batch_reschedule` | 可见班级范围受 `visible_klasses` 限制 |
| `manage_klasses` + `copy_klass` | `preview_copy`、`batch_copy` | 年级主任另需 `owns_klass?` 与 `klass_genre_allowed?`，越权班级在预览中拒绝并给出原因 |
| `view_reservations` + `generate_reservation_classes` | `preview_placement`、`batch_placement` | 预留范围受 `visible_reservations` 限制 |
| `manage_reserve_setting` | `update_threshold`、`reserve_rate_rules` 全部动作 | 年级主任无此能力，阈值只读；默认 50，整数 0..100；维度规则页同权限 |

- 跨校区 / 跨学期 / 越权的班级、教室、时段、预留 id 均通过当前上下文 scope 查询，查不到时返回 `404`（`head :not_found`）或拒绝，不返回名称。
- 所有写操作只写目标学期（下一学期）；不修改当前学期（来源）数据。
- 学员时段冲突不再阻断入班 / 复制 / 安置：照常入班，重定向流程改用 `flash[:warning]` 警告并在文案列出「姓名（冲突班级）」；工作台 / 抽屉预览以黄色警告列出 `preview_conflicts`；转班与重排的学员冲突仍按原规则拦截。

## 迁移与模型

- 唯一迁移 `db/migrate/20261214230000_add_reserve_rate_threshold_to_campuses.rb`：`campuses.reserve_rate_threshold`（integer，默认 50，非空）。
- `Campuse` 校验 `reserve_rate_threshold` 为 0..100 整数；不改 `reserve_min_attendances`。
- `ScheduleConflict` 提供 `same_day_possible?` / `slot_overlap?` / `between?`，供冲突判断复用。
- `ReserveRateRule`（迁移 `20261215150000_create_reserve_rate_rules.rb`）：`(campuse, semester)` 下的阈值维度规则，`grade` / `subject` / `genre` 均可留空作通配，`threshold` 整数 0..100；同一维度组合（含空值）在同校区同学期内模型层唯一（MySQL 唯一索引对 NULL 不适用，不建库级约束）；维度必须属于同一校区。`threshold_map(campuse:, semester:, klasses:)` 单查询按班返回命中阈值 `{ klass_id => threshold }`，匹配优先级三维 > 两维 > 单维 > 全通配（specificity 最大，同优先级取 id 小者），未命中不出现在 map 中，由调用方回落 `Campuse.reserve_rate_threshold`。
- 阈值三层语义：工作台「本次临时阈值」全局覆盖规则 > 班级命中的维度规则 > 校区默认。临时值不落库；`CopyService#build_plan` 与工作台班级池都经 `RateQuery(thresholds:)` 走同一 map，保证预览口径与执行口径一致；班级管理复制视图的预留率列 / 行尾复制入口（`SemesterKlassesController#set_batch_edit_reserve_rates` / `copyable_klass_ids`，复制视图入口 `edit=copy`，`copyable_klass_ids` 另要求 `owns_klass?`）同口径；复制视图的「批量复制」不再跳工作台：勾选班级在 modal（`dialog#batch_copy_modal`）里选学员范围后提交到 `SemesterKlassesController#preview_batch_copy`，响应只渲染 `turbo-frame#copy_preview_frame`（页面右侧 drawer，`copy-select` Stimulus 控制开合），预览内表单提交 `#batch_copy` 执行后同样回写该 frame；两端点复用本页 `CopyService`（无统一字段覆盖，只暴露 `source_klass_ids + student_scope + override_conflicts`），鉴权与阻断口径同工作台；已复制班（下一学期存在 `source_semester_klass_id` 回链的复制班）不再重复复制——`copyable_klass_ids` 剔除并显示「已复制」标记，`preview_batch_copy` / `batch_copy` 提交前同样剔除并在预览里说明名单（增量补充仍走工作台或班级详情页的单班复制抽屉）。

## 服务（`app/services/semester_scheduling/`）

- `RateQuery`：班级池与预留率预览口径。分母为来源学期（当前学期）在班人数（active `KlassStudent`）；分子为目标学期同科目预留去重人数；零在班班级预留率 0% 且不参与可复制/达标判断；阈值比较用原始比例 `>=` 阈值；构造参数 `thresholds:`（klass id → 阈值）按班覆盖标量 `threshold`；可按年级 / 科目 / 班型 / 期段 / 教师 / 达标状态筛选。
- `ConflictChecker`：班级级冲突（教师 / 教室）与学员冲突判断，返回带 `type` / `type_label` / `detail_label` 的冲突对象。
- `CopyService`：
  - `build_plan(source_ids:, student_scope:, unified:, overrides:, override_conflicts:)` 生成预览（不写库）与拒绝原因；
  - `execute(plan)` 整批单事务：业务性跳过（如年级不符）不回滚，时段冲突学员一并加入并记入 `conflict_labels` 供黄色警告提示，班级级校验失败或异常整批回滚；
  - 支持新建复制班、已复制班的增量补充（幂等：已入班不重复，仅补新预留）、`student_scope = all|paid`、统一字段覆盖、每班覆盖、序号冲突预检；
  - 不复制历史课次与考勤；预留回填为「已生成」并指向新班。
- `RescheduleService`：
  - 只更新 `time_slot_id` / `classroom_id` / `day_type` 三个字段，不调用既有 `update`；不自动调用 `courses#sync_calendar`，不改已开课次 `start_date`，不动历史考勤；
  - 学员冲突为硬拦截（含反向检查：重排后其它班学员与原班/新班互斥），`override_conflicts` 不能覆盖；
  - 教师 / 教室冲突只比较同学期同阶段（一期 / 二期互不冲突），默认拦截，勾选「已知晓，仍然保存」后允许执行；
  - 预览给出未开课次 / 已开课次统计与 `day_type` 影响说明。
- `PlacementService`：
  - 仅处理当前学期来源班的 pending（待分班）预留；
  - 默认展示未达标学员；可切换达标学员；目标只能为下一学期（目标学期）新建班（可设置年级 / 科目 / 班型 / 期段 / 教师 / 教室 / 时段 / 上课日 / 课次）或已复制班，不能选择任意其它班；
  - 年级不符、已生成等跳过并保持 pending；时段冲突学员一并加入并记入 `conflict_labels` 供黄色警告提示，请后续手动调整；教师 / 教室冲突默认拦截，可勾选覆盖；
  - 班级级失败整批回滚，`UnauthorizedGenre` 单独提示。

## Ahoy 审计事件

- 新事件：「批量复制班级」「批量重排」「安置预留学员」「保存预留率阈值」。
- 保留既有单班事件：「复制班级」「补充预留学员」「预留生成班级」「预留加入班级」不变。
- 事件属性含来源 / 目标班级 id、成功 / 跳过 / 冲突 / 失败计数、统一字段与每班覆盖、`override_conflicts` 及冲突明细、`channel` 等；不新增审计表。

## 边界与非目标

- 不改单班 `copy_create` 的既有校验、行为与测试；不改 `batch_enroll` 行为、文案与测试。
- 不改报表 `reserve_rate` 口径、不调用 `GradeReport`、不改 `reserve_min_attendances`。
- 不加 `(source_semester_klass_id, semester_id)` 唯一索引，不加新审计表 / 索引（`reserve_rate_rules` 表随阈值规则功能新增，见「迁移与模型」）。
- 不做跨校区 / 跨学校复制或安置；不复制历史考勤；不提供手机端 `/m`；不做全局实时锁；不改校历录入入口。
- 单班复制仍可沿用既有入口；本工作台只是批量/交替场景的新入口。
