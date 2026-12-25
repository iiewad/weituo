# 权限与授权体系

`AGENTS.md` 架构速览的展开：账号-校区授权、`AdminAccess`，以及年级主任归属同步与审计管线。

## User → UserCampuse → Campuse

- `UserCampuse`：role `admin` / `manager` / `grade_director`，JSON `grade_ids`，年级主任另有 JSON `genre_ids`。
- 授权在 用户管理 维护；例外：`Admin::SchoolsController#update` 会给操作管理员在新建每个校区上自动授权
  （role `admin`、**空 `grade_ids`**——新校区还没有自己的年级字典），否则新校区不会出现在导航栏校区切换器
  （其数据源是 `Current.user.campuses`）。
- 之后在 年级科目管理 新建的年级会自动追加进当前校区所有 `admin` 授权
  （`Admin::GradesController#grant_grade_to_campus_admins`）。
- `Admin::UsersController#sanitize_grade_ids!` 在 create/update 时剔除不属于该行校区的 grade ids
  （`user_campuses_controller.js` 按校区过滤 chip 的服务端对偶）；`sanitize_genre_ids!` 只保留合法班型码，
  非年级主任角色一律清空。
- 一个 `(campus, grade, genre)` 槽位只能属于一个主任：`UserCampuse` 校验 + `grade_director_scopes` 表唯一索引
  ——`UserCampuse` 每次保存把 JSON 授权镜像进该表，role 变更/destroy 时清空，因此并发保存不能重复占槽；
  JSON 列仍是查询的事实来源。
- 每个校区授权都必须有 role；role 为空或非法时不暴露任何年级/科目数据（`User#valid_campuse_grant?`）。

## AdminAccess

- `app/models/admin_access.rb` 是请求级权限对象，由 `AdminController#access` 暴露：
  持有 `can?` 能力与共享 scope（`visible_klasses`、`editable_students`、`visible_reservations`、`report_scope`）；
  旧的 `allowed_grade_ids` / `grade_director?` / `allowed_genre_codes` / `visible_klasses` 助手是 delegates。
- 共享 scope 均按授权年级圈定：`visible_klasses` 返回授权年级全部班级（同年级跨班型共享查看与操作）、`editable_students` 按授权校区 + 授权年级、`report_scope` 按授权年级；`manageable_grade?(grade_id)` 判断年级是否在当前校区授权范围内，`can_manage_klass?(klass)` 要求班级同校区且年级可管理，是班级编辑 / 复制 / 名单 / 预留 / 删准备班等操作的统一门槛。
- 班型不是操作权限：`allowed_genre_codes` 与 `(校区, 年级, 班型)` 槽位仅用于唯一归属人与归属展示；`owns_klass?` 只判断 `grade_director_id == user.id`，仅用于默认「只看归属于我的班级」筛选与归属展示，不再作为操作门槛；原 `klass_genre_allowed?` 已移除。
- 能力中文名与模块分组：`AdminAccess::CAPABILITY_LABELS` / `AdminAccess.module_labels_for`。
- 删除 / 恢复学员归 `delete_students` 能力，仅 `admin` / `manager` 具备；`grade_director` 可在授权年级内查看、新增、编辑与导入学员，但没有删除 / 恢复入口，直接请求 `destroy` / `restore` / `delete_batch` 会被 `require_capability!` 拒绝。
- 非 admin 的老带新检索限制在授权年级；非超管的预留生班也限制在授权年级（班型只校验合法性，不按 genre 授权拦；新班归属按目标槽位 `owner_for`）；
  manager 仍管理校区全部教师（年级主任不能）。

## 年级主任归属同步管线

- 创建带年级主任授权的账号、或更新其 role/grade/genre/campus 发生变化时，`Admin::UsersController`
  入队 `GradeDirectorClassAssignmentJob`（Solid Queue default 队列），调用
  `User#assign_current_semester_klasses!(school: Current.school)`（底层 `GradeDirectorClassOwnership`），
  把每份授权校区当前学期里 grade + genre 都匹配的班级逐一写上 `grade_director_id`（已归属的跳过）；
  只改姓名/密码不会入队。
- 删除或收窄授权入队 `GradeDirectorClassCleanupJob`：清掉该用户在被关闭 (campus, grade, genre) 组合上的
  班级归属，清理前重查当前授权。
- 两个 job 都接收 `GradeDirectorSyncRun` id（不是裸 user/pairs）：控制器经 `GradeDirectorSyncRun.enqueue!`
  写运行行（`grade_director_sync_runs`：user、job_type assignment/cleanup、status
  pending/running/succeeded/failed、params JSON、error_message、started_at/finished_at），job 把运行置为
  running/succeeded/failed；用户管理列最近 10 条并为失败提供重试按钮
  （`POST /admin/users/retry_sync`，复制失败行的 user/type/params 生成新 pending 运行再入队）。
- 运行行同时记录操作管理员（`actor_id`，取自 `Current.user`），job 驱动的归属变更在审计日志里保留操作人。
- 归属写入点：班级 create/copy 与预留生班的 `grade_director_id` 都经
  `GradeDirectorClassOwnership.owner_for`；`assign_current_semester!` / `clear!` / `backfill!` 用
  `update_all`/`update_columns` 绕过回调，故显式补写审计。
- 存量回填：`bin/rails grade_director:backfill_ownership`（支持 DRY_RUN=1）从旧 `created_by_id`
  推导归属（仅当匹配在职主任）；学员不回写，管理人仍保持动态计算。
  注意：`grade_director_id` 只是归属标签 / 审计值，不限制班级可见性，也不作为操作权限门槛（同年级年级主任跨班型共享全部班级操作）；新建班级或修改年级 / 班型时经 `owner_for` 按目标槽位重算归属，年级 / 班型未变保留原归属；`owns_klass?` 只用于默认「只看归属于我的班级」筛选与归属展示。删除班级与硬删学员仅超级管理员，不走归属判断。

## 审计日志

- 年级主任授权与班级归属变更写入 `grade_director_audit_logs`（`GradeDirectorAuditLog`：事件
  `grant_added`/`grant_removed`/`class_assigned`/`class_released`，actor、主任 `user_id`、校区、年级、班型、
  semester_klass）。
- grant 事件来自 `UserCampuse` 的 after_create/after_update/after_destroy（对 `saved_change_to_`
  role/grade_ids/genre_ids 做 diff）；class 事件来自 `SemesterKlass` 的 after_create/after_update 回调及
  `GradeDirectorClassOwnership` 的显式写入。
- 系统设置 → 审计日志（`Admin::AuditLogsController`，仅 admin，`/admin/audit_logs`）按当前 school 列出，
  支持事件/校区/主任筛选与分页。

## 权限预览与学员管理人筛选

- 用户管理每行的「权限」抽屉为当前校区/学期生成按账号预览：role、年级/班型名、
  `AdminAccess::CAPABILITY_LABELS` / `AdminAccess.module_labels_for` 给出的可见模块，
  以及可见班级数、可见学员数、（主任另有）管理学员数——与运行时同一套 `AdminAccess` scope，
  对校区在册学员做一次 `GradeDirectorAssignment.for_students`。
- 「在班学员管理」与「未入班学员跟进」两个学员列表共用 `StudentListFilters`
  （`app/controllers/concerns/student_list_filters.rb`）的 `manager` 筛选（空=全部、`mine`、`unassigned`、
  或某个主任 user id）：`apply_manager_filter` 经 `GradeDirectorAssignment.for_students` 解析 id 集合后
  `where(id:)` 过滤，分页与未入班跟进页的卡片计数留在 SQL 里；筛选只影响展示，绝不放大可编辑学员范围。
  沟通相关辅助（最近沟通 id / 最近沟通摘要 / 联系状态 / 关键词）按 `note_type:` 参数化，默认 `home_school`；
  在班页用家校评价 `communication_score`，未入班跟进页用销售意向 `intention`（`normalize_sales_intention`），
  两页的沟通统计互相隔离，不跨类型计数。
- 「重名检查」页（`/admin/duplicate_students`，需 `manage_students`）复用同一 `access.editable_students(Student).active` 范围，再用
  `Student.filter_by_duplicate_names(scope, Current.campuse.id)` 取同校区同年级重名学员；不区分在班 / 未入班，
  年级主任只能看到授权年级内的重名学员。在班 / 未入班两个列表不再提供重名筛选。
- 两页的未入班/在班口径统一由 `StudentScope#current_semester_in_class_student_ids`（当前学期 active 且
  `status = in` 的 `student_id` 子查询）给出：在班页 = `active` ∩ 该子查询，跟进页 = `active` \ 该子查询，
  首页 `@not_in_class_count` 也只排除 `status = in`（含本学期退课/转出）。手机端与 MCP 仍沿用旧的
  `StudentScope#apply_filter` 三档口径。

## 账号与登录约束

- `Current`（ActiveSupport::CurrentAttributes）持有 session 并委托 `user`；
  `Current.user.grades_by_campuse` / `subjects_by_campuse` 决定 manager 可见的年级与科目。
- 任何登录用户可从导航栏用户菜单改密码（`Admin::AccountsController`，`GET/PATCH /admin/account`）：
  只收 当前密码/新密码/确认，绝不触碰 `user_campuses`，分管年级与权限仍由 admin 在用户管理维护。
- 用户管理列出当前 school 有授权的账号 **加上完全没有校区授权的账号**（未授权账号可在此被授权）；
  只授权到其他 school 的账号保持隐藏。
- 账号支持 存档/恢复（`users.archived_at`，`User#archive!` 清 session 并释放年级主任授权使槽位可再分配）：
  列表默认 `active`，`status` 筛选 active/archived/all；被存档账号不能登录
  （SessionsController 只在 `User.active` 认证，Authentication 拒绝存档会话）；不能存档当前登录账号。
- 用户管理里超管不能重置另一个超管的密码（`User#super_admin?` = 任一校区授权 `role == "admin"`，
  因为密码是账号级全局的）：`Admin::UsersController#update` 拒绝为非本人超管提交非空密码，表单隐藏该字段；
  不带密码地改其姓名/授权仍可行，对方可自行改密。
- 登录人机验证（自建图形验证码，无第三方依赖）：
  - `LoginAttempts`（`app/models/login_attempts.rb`）用 `Rails.cache` 计数，IP 与归一化用户名双维度：
    `THRESHOLD = 3`、`WINDOW = 30.minutes`；key 用 `secret_key_base` 做 HMAC-SHA256，
    用户名归一化（NFKC / 去空白 / 小写 / 去音调）对齐 MySQL 排序规则。
    达到阈值后 `SessionsController#create` 必须先通过 `Captcha.verify`；验证码错误直接拒绝且不增加密码失败计数；
    登录成功调用 `LoginAttempts.clear`；桌面与手机（`Mobile::SessionsController < SessionsController`）共用计数。
  - `Captcha`（`app/models/captcha.rb`）纯 Ruby 绘制 5×7 点阵字形并手写 PNG 编码（stdlib zlib + CRC32），
    避免 libvips 启动时 `block_untrusted(true)` 拦截 SVG 及额外系统依赖；4 位字符、`TTL = 5.minutes`、
    不区分大小写与全角。代码摘要（SHA256）存 `Rails.cache`，随机 token 存加密 session，校验即删（一次性）。
  - `GET /session/captcha`（`sessions#captcha`，`Cache-Control: no-store`）；登录页仅在需要时渲染输入框与图片，
    Stimulus `captcha` 控制器负责点击图片 /「换一张」刷新（带时间戳绕过缓存）。
  - 控制器 `rate_limit` 显式命名（`login`、`captcha`）避免共享计数 key；`captcha` 参数已加入
    `filter_parameter_logging` 与 `SentryScrubber` 脱敏。
  - 测试环境 `Rails.cache` 为 null_store：缓存相关测试用 `with_memory_cache`
    （`test/test_helpers/cache_test_helper.rb`），固定验证码用 `with_captcha_code`
    （`test/test_helpers/captcha_test_helper.rb`）。
