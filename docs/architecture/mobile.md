# 手机端 /m

独立的 `/m`（`namespace :mobile, path: "m"`）给校区管理员打考勤、查学员；桌面 `/admin` 不受影响。

## 布局与资源

- 布局 `app/views/layouts/mobile.html.erb` 只加载内置的 WeUI for Work
  （`vendor/weui/weui.min.css`，主色 #287de1；weui.js 1.2.28 的 UMD `weui.min.js`；
  经 `config/initializers/assets.rb` 加入 propshaft 路径，页面用全局 `weui` 调 actionSheet/confirm/toast）
  与手写的 `app/assets/stylesheets/mobile.css`，**不加载 tailwind/daisyUI**。
- JS 入口 `app/javascript/mobile.js` + `app/javascript/mobile/controllers`（importmap `pin "mobile"`），
  与桌面控制器隔离。

## 控制器复用

- `Mobile::` 控制器继承 `MobileController < AdminController`（`MobileFlow` concern 负责手机布局与
  登录/校区回跳；工作台只切换校区，当前学期取学期管理里的标记），
  所以 `Current` 上下文、`allowed_grade_ids`、`campuse_semester_klasses` 全部复用。
- 登录走 `Mobile::SessionsController < SessionsController`（覆盖 `new_session_path` /
  `after_authentication_url` 回 `/m`）。
- 考勤只暴露 `mark` 与按顺序的 `start`：`Mobile::CoursesController < Admin::CoursesController` 覆盖
  `course_page_path`；`Mobile::AttendancesController < Admin::AttendancesController` 通过覆盖
  `attendance_page_path` / `attendance_row_partial` / `attendance_flash_partial` 三个落点复用同一套
  状态机与错误文案，Turbo Stream 只替换手机行 `dom_id(klass_student)`。

## 功能范围

- 班级列表支持年级/科目/教师 chips 筛选（选项来自当前学期实际有班的集合，未知 id 按未筛选处理）。
- 一次只开下一课；没有开班、批量开课/改开课日期、转出、手动转入转出、导入/升年级/报表。
- 学员列表：姓名搜索、年级与报名状态（在班 / 有退课 / 未入班，复用 `StudentScope#apply_filter` 的**旧三档口径**，
  不随桌面拆分为「在班学员管理 / 未入班学员跟进」而改变：`not_in_class` 只排除当前学期有 `in/out` 报名的学员，
  桌面跟进页还会包含本学期退课 / 转出 / 归档学员）筛选；
  列表行和详情都显示「管理人」（`GradeDirectorAssignment.for_students`，规则同桌面：
  当前学期在班最高班型 → 全退课时该学期退课前最高班型 → 最近有报名记录的学期）。
- 学员可新增（`/m/students/new`，`campuse_id` 强制当前校区、年级需在授权范围）与编辑
  （按授权年级取数，越权 404）；编辑页用 nested attributes 新增/修改监护人
  （`guardian_rows_controller.js` 追加空白行，删除仍走桌面）。
