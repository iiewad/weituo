# 维拓校务管理平台

培训机构教务管理后台，管理校区、学期、班级、课次、学员报名与考勤，并提供班级经营报表。

技术栈：Rails 8.1 / Ruby 3.3.14 / MySQL / Hotwire（Turbo + Stimulus）/ Tailwind CSS v4 + daisyUI / importmap（无 JS 打包步骤）。后台作业、缓存、Action Cable 均基于生产数据库（solid_queue / solid_cache / solid_cable）。

给 AI 助手的完整架构与约定见 [AGENTS.md](AGENTS.md)；面向教务人员的日常操作说明见 [docs/user_guide.md](docs/user_guide.md)；转入 / 转出 / 退课 / 移出的完整梳理见 [docs/attendance_operations/README.md](docs/attendance_operations/README.md)。

## 快速开始

```bash
bin/setup                 # 安装依赖、准备数据库（默认随后启动 bin/dev）
bin/setup --skip-server   # 只准备环境，不启动服务
bin/dev                   # Rails + Tailwind watcher（改样式必须开着）
bin/rails test            # 全量测试
bin/rails test test/models/semester_test.rb:18   # 单个用例
bin/ci                    # 全套本地检查：rubocop / bundler-audit / importmap audit / brakeman / 测试 / seeds
bin/rails data:integrity  # 约束迁移前检查重复/孤儿数据
```

单独检查：`bin/rubocop`、`bin/bundler-audit`、`bin/importmap audit`、`bin/brakeman`、`bin/rails tailwindcss:build`。

本地 MySQL 通过 `/tmp/mysql.sock` 以 root 免密连接，库为 `weituo_development` / `weituo_test`；`db/seeds.rb` 会先清空业务数据，再生成覆盖学校/校区/学期、班级、课次、考勤与授权账号的演示数据（1 个校区，4 个学期，7–9 年级，数学/英语/物理/化学全部科目均开设提高/精英/创新/兴趣/超常 5 种班型，每学期 45 个班，共 270 名学员：每年级 80 名常规 + 6 名本学期新生 + 4 名重名实验档案）。测试用 `fixtures :all`，认证用 `sign_in_as(users(:one))`。

演示账号密码均为 `password`：`admin`（超级管理员，全部年级）、`manager`（管理员，全部年级）、`user7` / `user8` / `user9`（7/8/9 年级提高/精英班年级主任）、`user7s` / `user8s` / `user9s`（7/8/9 年级创新/兴趣/超常班年级主任）。

## 角色与权限

| 角色 | `UserCampuse.role` | 可见范围 |
| --- | --- | --- |
| 超级管理员 | `admin` | 全部菜单，含用户管理、学校管理、学期管理、年级科目管理与系统设置 |
| 管理员 | `manager` | 按 `grade_ids` 限定的年级与科目；维护校务管理，但不能进入系统设置、不能授予超级管理员 |
| 年级主任 | `grade_director` | 按 `grade_ids` 限定授权年级；同年级主任跨班型共享全部班级与学员操作（开班只校验授权年级），`genre_ids` 仅决定唯一归属槽位与归属展示；学员按授权年级查看 / 编辑 |

用户通过 `UserCampuse` 关联到校区，一个用户可有多个校区授权，每个授权带一份 JSON `grade_ids`（年级）；管理员与年级主任还带 `genre_ids`（授权班型，用于 `(校区, 年级, 班型)` 唯一归属槽位、学员「管理人」归属与展示，不作为同年级操作门槛）。`Current.user.grades_by_campuse` / `subjects_by_campuse` / `genre_ids_by_campuse` 决定筛选、表单与归属里可用的年级、科目和班型。

**当前上下文**：登录后 `AdminController#set_current_context` 把当前校区、学校、学期写入 `Current`（校区记在 session 里，手机端也只切换校区）。学期固定取当前校区标记的「当前学期」（`semesters.current`，每校区唯一，由模型回调保证），只能在「学期管理」里改动，顶栏不再提供学期切换。所有列表与详情默认按这三个上下文过滤；查看其它学期的数据在页面内筛选（班级管理、统计报表有学期筛选；预留表固定「当前学期续下学期」；班级详情按 id 打开不限学期）。

账号以用户名 + 密码登录（`users` 表无邮箱字段）：登录后可在用户菜单「修改密码」自助改密；忘记密码由管理员在「用户管理」中重置。账号支持存档（`users.archived_at`，存档后清除登录态且无法再登录，可在「已存档」筛选中恢复）。

## 术语与数据模型

| 业务名词 | 模型 / 表 | 说明 |
| --- | --- | --- |
| 学校 | `School` / `schools` | 登录/分组壳，只维护校区与用户校区授权，不挂业务数据 |
| 校区 | `Campuse` / `campuses` | 模型名是刻意的单数拼写，勿改；学期、年级、科目、班级、学员、教师、日校均按校区隔离 |
| 学期 | `Semester` / `semesters` | 属于校区，按 `seq` 排序；`current` 标记当前学期（每校区唯一） |
| 年级、科目 | `Grade` / `Subject` / `GradeSubject` | 按校区维护的字典（校区内 level/name、code/name 唯一）；`GradeSubject` 是校区某学期开设的年级科目组合 |
| 日校 | `DaySchool` | 学员就读的全日制学校 |
| 教师 | `Teacher` | 属于校区，带科目 |
| 学员、监护人 | `Student` / `Guardian` | 属于校区，可带年级、日校、家庭住址；监护人可带关系与职业 |
| 推荐关系 | `StudentReferral` / `student_referrals` | 学员之间的推荐入学关系，被推荐学员唯一 |
| 预留 | `Reservation` / `reservations` | 学员 + 预留目标学期 + 年级 + 科目 + 班型 + 可选教师 + 来源班级（决定源学期与阶段），同一学员同一学期同一科目唯一；生成班级后记录 `semester_klass` |
| 班级 | `SemesterKlass` / `semester_klasses` | 学期 + 阶段（一阶段 / 二阶段）+ 校区 + 年级 + 科目 + 班型 + 序号 |
| 课次 | `Course` / `courses` | 班级下按 `seq` 排列的一节课，有 `start_date` 表示已开课 |
| 报名 | `KlassStudent` / `klass_students` | 学员与班级的关系，状态 `in` / `out` / `transfer` |
| 考勤 | `Attendance` / `attendances` | 每个「课次 × 报名」一条记录 |
| 补课记录 | `MakeupAttendance` / `makeup_attendances` | 跨班补课：学员 + 补课课次 + 原班；不写入补课班报名，同一课次唯一 |
| 用户、授权、会话 | `User` / `UserCampuse` / `Session` | 登录与权限 |

`klasses` 表仍存在于 schema，但没有对应模型，也不参与现有流程。

```mermaid
flowchart LR
  School[学校] --> Campuse[校区]
  Campuse --> Semester[学期]
  Semester --> SK[班级]
  SK --> Course[课次]
  SK --> KS[报名]
  Student[学员] --> KS
  Course --> Att[考勤]
  KS --> Att
```

## 核心业务流程

### 1. 开班

入口：`班级管理 → 开班`，或 `POST /admin/semester_klasses`。

- 必填：学期、阶段（一阶段 / 二阶段）、年级、教师、校区、班型（`TG` 提高 / `JY` 精英 / `XZ` 创新 / `XQ` 兴趣 / `CC` 超常）、序号、`times`（课次数）
- **科目由教师带出**，不由表单单独指定
- 唯一性：`学期 + 阶段 + 校区 + 年级 + 科目 + 班型 + 序号` 不可重复；同一学期的一阶段、二阶段可以重复使用班型与序号
- 创建后 `after_create` 自动生成 `times` 门课次（`seq` 从 1 开始，均无 `start_date`）
- 班级名规则：`期次 + 年级 level + 科目首字 + 班型中文首字 + 序号`，例如 `一期7数提1`、`二期7数提1`；自动序号按阶段独立计算

### 2. 学员报名与批量导入

`Student#join_klass(semester_klass, course_seq: 1)` 要求学员的年级、校区与班级一致；不匹配直接跳过。

- 从第 1 课入班：仅为**已开课**的课次生成考勤
- 插班（从第 N 课入班）：第 N 课之前的课次补记为 `absent`，第 N 课及之后已开课的课次生成 `normal` 考勤
- 班级表单的学员名单改为搜索勾选同年级学员，并选择入班课次（默认第 1 课）
- 班级详情的学员名单支持搜索勾选同年级且未入班的学员，也可切换为粘贴「姓名,入班课次」名单批量加入（没有档案的姓名会自动按本班年级建档）；保存后按各自入班课次插班，之前课次补记 `absent`

学员支持软删除（`students.deleted_at`）：删除后从列表和选班名单隐藏，历史班级与考勤保留，可在「已删除」筛选中恢复。学员页「批量导入」抽屉支持下载导入模板（`StudentImportTemplate`）、上传 `.xlsx`（`Student.add_by_xlsx`，首行表头可有可无）：`姓名,性别,生日,年级level,层级,入学学期,日校[,日校班级][,家庭住址][,监护人姓名,监护人电话,监护关系,监护人职业]…`（监护人按 4 列一组可重复，写多名）；日校班级、家庭住址与监护人各列可选，填写电话即建档（姓名、关系、职业可留空）；年级、日校不匹配或不在授权范围的行会跳过（提示里逐行列出未导入学员的行号、姓名与原因），只建学员档不自动入班。教师管理页提供「导入」抽屉，按「科目,姓名,电话」逐行粘贴建档；日校管理也支持粘贴名称批量导入，监护人另有 `add_by_text` 文本导入。学员档案可记录推荐人（`StudentReferral`，`referrer_id` / `referred_id` 均指向学员），新增/编辑时按姓名搜索本校区学员；被推荐学员只能有一位推荐人。侧栏「推荐看板」汇总推荐总数、推荐人排行、被推荐学员年级分布与推荐明细，可按推荐人年级和时间范围（本月 / 近3个月 / 近12个月）筛选，明细另支持姓名搜索。同名学员按校区、年级和姓名自动编号（`students.name_seq`，各年级分别从 1 累加；改名或转年级时原序号未被同年级同名学员占用则保持不变；新增/编辑/导入时姓名尾部数字直接作为序号，「张三2」存为姓名「张三」、`name_seq` 2，冲突时顺延；编辑已有学员时可直接修改「重名序号」，须为正整数且不能与同校区同年级同名的其他学员重复，冲突提示保存失败），选择器与考勤/报表展示会带「序号 N」；学员列表默认 30 条/页，可在底部切换 20 / 30 / 50 / 100；可按姓名、年级、管理人筛选，另有「重名检查」（同年级同名），并按「全部 / 在班 / 有退课 / 未入班 / 已删除」分栏。学员年级不再手动批量升级，改由「升年级」页的年度批次完成：7 月 1 日起 admin/manager「预览 → 确认执行」，按年级 +1 映射把在册学员升入下一年级（只更新年级，不调整班级报名），写审计、同一学年（campuse × 学年）幂等；旧 `StudentGradePromotionJob` 定时任务已降级为仅提示，不再改动数据。

### 3. 开课与考勤生成

`PUT /admin/semester_klasses/:id/courses/:id/start` → `Course#start!`：

- 写入 `start_date`（默认今天），已开课则直接返回（幂等）
- 为该班级**所有报名学员**生成 `Attendance`，初始状态 `normal`
- 班级所有课次都有 `start_date` 时，`SemesterKlass#ended?` 为 true（结课）

已开课课次的日期可改：`PATCH /admin/semester_klasses/:id/courses/:id/reschedule` → `Course#reschedule!`，参数 `start_date`、`cascade`、`interval_days`。默认只改当前课次；`cascade` 为真时把后面**已开课**的课次按「新日期 + 间隔 × 次序」顺延，未开课课次不动。只改日期，不触碰任何考勤记录。班级详情页点表头日期打开抽屉，可勾选「后续已开课课次按间隔顺延」，抽屉内实时预览顺延后的区间。

班级详情页以「学员 × 课次」矩阵展示考勤，未开课的课次显示「未开课」。

### 4. 考勤状态流转

状态：`normal` 正常、`absent` 缺课、`filled` 补课销假、`personal_leave` 事假、`sick_leave` 病假、`quit` 退课、`transfer` 转出、`transfer_in` 转入（由真实转班生成，表示该课次学员尚未转入本班、未在本班就读，不计出勤/预留次数）。最后打标人和时间看 `marked_by_id` 与 `updated_at`；转出目标班记录在 `transfer_target_klass_id` 外键上，用于在原班提示回班路径；转入来源班与入班课次记录在 `KlassStudent.transfer_source_klass_id` / `transfer_in_seq` 上，用于转入班考勤格的「转入」详情展示。

| 事件 | 允许从 | 到 | 额外副作用 |
| --- | --- | --- | --- |
| `mark_absent` | `normal` / `filled` | `absent` | 记 `absent_at` |
| `mark_personal_leave` | `absent` / `normal` / `filled` | `personal_leave` | 记 `personal_leave_at`，**要求课次已开课** |
| `mark_sick_leave` | `absent` / `normal` / `filled` | `sick_leave` | 记 `sick_leave_at` |
| `mark_filled` | `absent` / `personal_leave` / `sick_leave` | `filled` | 只改当前课次状态 |
| `mark_quit` | `absent` / `normal` / `personal_leave` / `sick_leave` / `filled` | `quit` | 级联后续课次 + 报名转 `out` |
| `mark_transfer` | `absent` / `normal` / `personal_leave` / `sick_leave` / `quit` / `filled` / `transfer_in` | `transfer` | 级联后续课次 + 报名转 `transfer`；覆盖前状态记入 `status_before_transfer` |

打标入口是 `PUT /admin/semester_klasses/:sk_id/courses/:course_id/attendances/:id/mark?status=...`，控制器按白名单分派 `mark_*!`，未知 status 会被忽略。

```mermaid
stateDiagram-v2
    [*] --> normal
    normal --> absent: mark_absent
    normal --> personal_leave: mark_personal_leave
    normal --> sick_leave: mark_sick_leave
    normal --> quit: mark_quit
    normal --> transfer: mark_transfer
    absent --> filled: mark_filled
    personal_leave --> filled: mark_filled
    sick_leave --> filled: mark_filled
```

`transfer` 是终态，不可撤销；要回原班，需在转入班勾选学员后点工具栏「转出」并选择原班（控制器允许目标班存在 `transfer` 状态的报名，并以 `join_klass(..., reinstate: true)` 恢复在班）。

`transfer_in`（转入）由转出动作对目标班入班课次之前的已开课次直接 `update!(status:)` 生成，入班前课次在转入后才补开课时由 `Course#start!` 同样生成。除反向转班外它不可操作：对这类行调用缺课 / 请假 / 补课 / 退课等 `mark_*!` 会触发 `AASM::InvalidTransition`；唯一允许的是从转入班尚未就读的「转入」课次反向转出（`mark_transfer`），用于转回原班。考勤卡不提供手动标记转入 / 转出（只改单格而不改报名会扭曲统计报表）；转入转出必须走转出抽屉的真实转班。

### 5. 跨班补课

班级考勤表**课次列**的「＋」→ 先选课次，再从同年级 / 同科目（可跨班型）其他班、且原班该课次已标缺课 / 事假 / 病假的学员里选人（多候选优先原班已缺课 / 请假者，再稳定排序取一）→ 登记。`MakeupAttendance` 只写补课班级，不创建补课班的 `KlassStudent`（不入班）；补课班考勤表与考勤导出多一行「补课 · 来自 X 班」，对应课次显示「补」。原班考勤不改动，源班考勤格与导出显示「外补」标记（底层仍是缺课 / 事假 / 病假，不计原班出勤）；外补格不能改考勤，但点开可直接取消补课记录，取消后恢复可操作。补课记录不计入补课班在班人数与预留率。

### 6. 退课 / 转出的级联

在某课次标记 `quit` 或 `transfer` 时，不只是改这一条考勤：

- **后续所有课次**（`seq > 当前课次`）自动生成/更新考勤为 `quit` 或 `transfer`
- 对应的 `KlassStudent` 转为 `out`（退班）或 `transfer`（转出）
- 退课学员回班只能走班级底部 `KlassStudentsController#reinstate`，最近一整段连续退课的考勤恢复 `normal`；考勤卡不再提供 `mark_rejoin`，转出不可撤销
- 转出到目标班时，入班课次按源班转出课次对齐（取「转出课次 + 1」与「目标班首个未开课课次」的较大者；目标班已结课时按对齐课次或最后一课）；入班课次之前的课次统一标记为只读的 `transfer_in`（转入）——已开课的由转出动作标记，转入后才开课的由 `Course#start!` 标记——不再沿用源班考勤，源班真实考勤原样保留在源班；反向转回时同样保留原班真实考勤，此前被转出覆盖的课次按 `status_before_transfer` 快照恢复原状态，只有缺失 / 从未有真实考勤的课次才改为 `transfer_in`

`KlassStudent` 自身状态机：`in`（初始）→ `out` / `transfer`，`transfer` 与 `out` 之间可互相转换（班级页不再提供转出撤销）。

### 7. 班级预留报表（并入统计报表）

入口：`统计报表`（`GET /admin/statistics_reports?tab=class`）的「班级预留」页签，可按年级、科目、教师、班型筛选，学期跟随页面顶部共享筛选；展示班级人数与预留率。分母均为**当前在班学员数**。

| 指标 | 口径（以代码为准） |
| --- | --- |
| 预留率 `reserve_rate` | 当前在班学员中，已报**下学期同科目班级**且在该班出勤（正常/补课）达到阈值的占比；达标后在下学期班级退课 / 转出的学员仍计入分子 |

班级预留报表区块顶部还有 3 个汇总卡：统计班级数、在班学员人次、平均预留率。预留阈值按校区配置（页头的「预留设置」，默认 4 次），下学期未开课时预留率为 0。

统计报表（`GET /admin/statistics_reports`）顶部有统计总表 / 班级预留两个服务端页签（默认统计总表，`?tab=class` 可直达班级预留），共用学期筛选（含「全部学期」），页签链接保留学期与班级筛选。统计总表按目标 Excel 的六个区块做成二级子页签（汇总 / 明细 / 新增分类汇总 / 纯新生 / 拓科 / 回流），默认「汇总」，一次只渲染一个区块，状态保存在 `section` 参数中（刷新 / 后退 / 分享可还原），统计卡与口径说明常驻；基数 / 实际预留 / 预留率按「科次」（人-科，同一学员同一科目跨一期 / 二期只算一次），新增按人数（姓名 + 年级去重）；预留 = 统计学期在班且下一学期同科目班上课达到校区最少次数；纯新 / 拓科 / 回流按分类学期（统计学期的下一学期，如「暑续秋」看秋季新增）统计，无下一学期时回落到统计学期，占当季比例的分母是分类学期在读人数。选择「全部学期」时统计总表与班级预留回落到当前学期。导出总表仍为十个 Sheet（明细、汇总、新增分类汇总、纯新生 / 拓科 / 回流名单、班级预留报表、班级预留学员明细、新增拓科回流报表、新增拓科回流学员明细）；选择全部学期时前六个 Sheet 和班级预留按当前学期导出，新增拓科回流报表覆盖全部学期。

### 8. 复制班级

入口：`复制班级`（`/admin/semester_klasses/copy`）。目标学期可选当前学期及其之后的学期（`seq >= current.seq`）；候选班级为 `seq < target.seq`，因此：

- 目标为当前学期时，来源是历史学期（原有能力）。
- 目标为未来学期时，来源包含历史学期和当前学期，可把本学期班级复制到新学期。

复制时按新表单重新生成班级：**归属目标学期与当前校区**、科目由所选教师带出、按 `times` 重建课次。学员改为搜索多选：默认勾选源班的在班学员，退课/转出默认不选；可搜索并勾选同年级其他学员一起带入，只加入与目标年级一致的学员。**不会**把源班级的报名关系直接带过来。

复制到未来学期后，会回到复制页并保留目标学期；之后在「班级管理」里切换学期筛选即可查看（班级详情按 id 打开，不限学期）。

### 9. 校区切换与学期筛选

当前学期由「学期管理」的 `current` 标记决定，全站默认按它取数，顶栏和手机端都不再提供学期切换。校区仍可在顶栏下拉切换（写入 session 与 `Current`），班级列表、报表等随之切换作用域。查看其它学期的数据不在全局切换，而在页面内筛选：班级管理（`q[semester_id_eq]`）、统计报表（`semester_id`）带学期筛选，默认当前学期；预留表固定展示当前学期续下学期的数据，不提供学期筛选；班级详情、课次、考勤、报名等按 id 打开的页面使用不限学期的校区范围（`AdminController#campuse_klasses`），可直接查看历史学期的班级；写操作走 `campuse_writable_klasses`，只允许当前及历史学期，未来学期的班级在设为当前学期前只读。

## 页面入口

| 路径 | 用途 |
| --- | --- |
| `/` | 首页概览（学员 / 班级 / 课次 / 快捷入口） |
| `/admin/semester_klasses` | 班级管理 |
| `/admin/statistics_reports` | 统计报表（统计总表六子页签 / 班级预留两个页签，共用学期筛选，可导出总表） |
| `/admin/semester_klasses/copy` | 复制班级（可选目标学期） |
| `/admin/reservations` | 预留表（当前学期续下学期的预留名单，按年级 / 科目 / 班型 / 教师 / 状态筛选，一键生成分班） |
| `/admin/teachers` | 教师管理 |
| `/admin/users` | 用户管理 |
| `/admin/schools` | 学校管理（学校名称与校区） |
| `/admin/semesters` | 学期管理（按校区维护学期与「当前学期」标记，超级管理员与管理员可用） |
| `/admin/grade_subjects` | 年级科目管理（按学期启用/取消组合并设置课次） |
| `/admin/day_schools` | 日校管理（按校区维护日校名单） |
| `/admin/student_exclusions` | 排除审核（按学期发起 / 审批 / 撤销特殊学员排除） |
| `/admin/referrals` | 推荐看板（推荐汇总、排行、年级分布与明细导出） |
| `/admin/analytics` | 访问统计（超级管理员专属） |
| `/admin/audit_logs` | 审计日志（超级管理员专属） |
| `/jobs` | 后台任务面板（Mission Control Jobs，超级管理员专属） |
| `/m` | 手机端（工作台、班级考勤、学员查询） |
| `/session/new` | 登录 |

除登录、密码相关页面与 `/up` 健康检查外，所有页面都要求登录。

## 测试

- `test/models/`：模型与状态机、报表口径、批量导入
- `test/controllers/`：各控制器 action 的功能测试（含鉴权、失败路径、副作用断言）
- `test/integration/`：重点业务场景端到端流程——班级全生命周期、跨学期报表、学期/校区切换与权限作用域

`bin/ci` 会跑完 rubocop、bundler-audit、importmap audit、brakeman、测试与 test 环境 `db:seed:replant`，与 CI 一致。

## 部署

Kamal，配置见 `config/deploy.yml`；生产使用 4 个 MySQL 库（主库 + cache / queue / cable），连接串由 `*_DATABASE_URL` secrets 提供，后三者通过 `config/database.yml` 的 `migrations_paths` 各自管理迁移（这些目录当前尚未在仓库中创建）。Solid Queue 跑在 Puma 进程内（`SOLID_QUEUE_IN_PUMA`）。

后台任务面板：接入 [Mission Control Jobs](https://github.com/basecamp/mission_control-jobs)，挂在 `/jobs`（只对超级管理员开放，复用应用登录，不走引擎自带的 HTTP Basic 认证），可查看队列、worker、失败/定时任务并重试或丢弃；生产读 solid_queue 的 queue 库，开发与测试环境的 Active Job 适配器是 async，面板里会是空的。

错误上报：接入了 Sentry（`sentry-rails`），只在 production 生效；错误全量上报，性能只采 10% 的事务（`traces_sample_rate = 0.1`，不做 CPU profiling，嫌多就调低或设 0）。DSN 放在 Rails credentials 的 `sentry.dsn`：

```
bin/rails credentials:edit
# 加入：
sentry:
  dsn: https://<key>@o<org>.ingest.sentry.io/<project>
```

不需要额外的部署 secret。上报前由 `app/models/sentry_scrubber.rb` 统一脱敏——请求体、查询串与 breadcrumb 里含 name / phone / address / remark / guardian 等字段一律替换为 `[Filtered]`，用户只保留账号 id。

CI/CD：`.github/workflows/ci.yml` 在 PR 和 push `main` 时跑 `bin/ci`；`.github/workflows/cd.yml` 由 **CI 在 main 上成功完成后**触发 `kamal redeploy`，并固定签出 CI 验证过的那个 commit。推送 `main` 会触发部署，请谨慎。

镜像仓库为阿里云 ACR 个人版，不接受 OCI attestation manifest，因此 `config/deploy.yml` 关闭了 buildx 的 `provenance` / `sbom`。
