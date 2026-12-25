# 班级复制、冲突检查与预留入班服务

`SemesterScheduling::` 命名空间保留为共享服务层（`app/services/semester_scheduling/`），不提供独立页面；
现有入口分别是班级管理复制视图、批量编辑冲突提示、预留表批量生成 / 加入班级，以及班级详情预留抽屉的直接入班 / 开设下学期新班级。
原「学期交替排课」工作台（班级池、临时/保存阈值、批量重排、安置预留学员）已下线；
预留率阈值（原按年级/科目/班型维度规则与校区默认 `campuses.reserve_rate_threshold`）均已删除
（迁移 `db/migrate/20261217130000_drop_reserve_rate_rules.rb`、`db/migrate/20261217140000_remove_reserve_rate_threshold_from_campuses.rb`）：
复制视图只展示预留率，不再做达标判断，是否把班级复制到下一学期由用户自行判断
（有 `copy_klass` 权限、存在下一学期、班级在授权年级内且未复制即可复制；年级主任可复制授权年级内全部班级，默认「只看归属于我的班级」仅筛选；复制受学期锁约束：源班可在**当前学期或历史学期**（历史学期是只读参照：可复制、不可改动），准备中 / 更晚学期的班不能发起复制；目标学期固定为当前学期的**下学期**（`preparing`，属准备类白名单）；单班复制抽屉可选择班级阶段，
春秋学期周六班默认第一阶段、周日班默认第二阶段，暑寒学期默认第一阶段；复制到春秋学期时上课日随阶段默认
第一阶段周六班、第二阶段周日班；单班与批量复制都不要求预留登记，无预留时生成暂无学员的班级；
批量复制仍跳过无在班学员的班级；目标班归属按目标年级 + 班型槽位经 `owner_for` 重算）。

## 入口与调用方

| 服务 | 调用方 | 用途 |
| --- | --- | --- |
| `CopyService` | `Admin::SemesterKlassesController`（单班 `copy_create`、复制视图 `edit=copy` 的 `preview_batch_copy` / `batch_copy` / `add_new_reserved_students`） | 单班复制与复制视图批量复制共用名单、回填、增量规则 |
| `ConflictChecker` | `Admin::SemesterKlassesController#set_batch_edit_context` | 批量编辑表格的班级教师 / 教室冲突标记 |
| `RateQuery` | `CopyService#build_plan` | 按「班级卡片口径」计算来源班预留率，用于无在班学员拦截与已复制班判定 |
| `PlacementService` | `Admin::ReservationsController`（`generate_classes` / `batch_enroll`）、`Admin::SemesterKlassesController#reserve`（预留抽屉 join / create） | 预留表分组设置、新建班级与学员入班；班级详情预留抽屉复用建班 / 入班 |

## 预留率口径

- 分母 = 来源班 `KlassStudent.active.where(status: "in")` 人数；分子 = 分母学员中目标学期同科目有
  `Reservation` 的人数（按 `[subject_id, student_id]` 去重，不限定来源班、不区分 paid、不应用排除名单）。
- 不调用 `GradeReport` / `StatementReport` 的报表口径；零在班班级预留率 0%（复制视图显示 `-`）。
- 复制视图「预留率」列由 `Admin::SemesterKlassesController#set_copy_view_reserve_rates` 计算展示，
  仅展示比例与预留 / 在班人数，不设阈值或达标门槛；原维度规则、临时阈值与校区默认阈值均已删除。

## CopyService

- 类方法：`copied_klass_for`、`roster_reservations`、`enroll_roster`、`add_new_reserved_students`、
  `mark_reservation_generated`，供单班复制与复制视图共用；单班 `copy_create` 与批量复制都不要求
  目标学期已有预留，无预留时仍创建班级（名单为空，不回填预留）。
- 实例：`build_plan` 生成预览（不写库）与拒绝原因；`execute(plan)` 整批单事务，业务性跳过（如年级不符）
  不回滚，时段冲突学员一并加入并记入 `conflict_labels` 供黄色警告提示，班级级校验失败或异常整批回滚。
- 支持新建复制班、已复制班的增量补充（幂等：已入班不重复，仅补新预留）、`student_scope = all|paid`、
  每班覆盖、序号冲突预检、教师 / 教室冲突覆盖；不复制历史课次与考勤；预留回填为「已进班」并指向新班。
- 复制视图批量复制（`edit=copy`）在页面右侧 drawer（`turbo-frame#copy_preview_frame`，Stimulus `copy-select`）
  内完成预览与执行：只暴露 `source_klass_ids + student_scope + override_conflicts`，无统一字段覆盖；
  已复制班（下一学期存在 `source_semester_klass_id` 回链）由 `copyable_klass_ids` 剔除并显示「已复制」标记，
  提交前同样剔除；增量补充走单班复制抽屉。执行成功写入 Ahoy 事件「批量复制班级」。
  行尾「复制」按钮与批量勾选均由 `copyable_klass_ids` 判定（`copy_klass` 权限、下一学期存在、班级在授权年级内，且当前视图学期为可运营的当前学期），
  无预留登记也显示且可勾选；不再按预留率拦截。

## ConflictChecker

- 学员冲突沿用 `ScheduleConflict` 口径；教师 / 教室班级级冲突只比较同校区、同学期、同阶段
  （一期 / 二期互不冲突），双方均有默认时段、时段重叠且可能同天；返回带 `type` / `type_label` 的冲突对象。
- `batch_by_klass` 为批量编辑表格一次性计算冲突索引（`index_by_id` 辅助）；`klass_conflicts` 可对单个候选班比较。
- 批量编辑保存冲突班时照常保存，仅以红色告警提示。

## PlacementService

- 仅保留类方法，供预留表与班级详情预留抽屉使用：
  - `configured_times(semester, grade, subject, campuse:)`：读取年级科目矩阵的课次数，缺省 16；
  - `klass_settings_for(sample, settings:, campuse:)`：弹窗分组自定义班级信息，缺省回退预留本身取值；
  - `create_klass_for(...)`：按分组设置建班，并按目标年级 + 班型槽位经 `GradeDirectorClassOwnership.owner_for` 写入年级主任归属；
  - `enroll(klass, reservations)`：学员年级与班级年级一致才可进班；已升级学员入班并把预留回填为已进班，
    同学期同科目重复加入仅提醒，时段冲突学员照常加入并返回冲突名单供黄色警告提示；
    返回 `[已加入, 年级不符跳过, 同科目重复加入, 时段冲突已加入, 未能加入]`。

## 边界

- 不提供跨校区 / 跨学校复制或安置；不复制历史考勤；不改单班 `copy_create` 与预留表 `batch_enroll` 的既有行为。
- 不加 `(source_semester_klass_id, semester_id)` 唯一索引，不加新审计表 / 索引。
