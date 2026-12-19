# Excel、推荐看板、指南、UI 与运维杂项

`AGENTS.md` 架构速览的展开。

## Excel 导出与导入

- 导出统一用 caxlsx，实现在 `app/models` 的 plain Ruby 类：
  `AttendanceWorkbook` / `AttendanceSheet`、`StatementSheet`、`ReferralSheet`、`StudentImportTemplate`、
  `ExamScoreSheet` 等。
- 学员导入（`Admin::StudentsController#import`，admin/manager/grade_director 可用，行限定在账号授权年级）
  经 roo 接受 .xlsx（`Student.add_by_xlsx`）：年级/日校不匹配的行跳过；匹配到的学员**更新**
  （校区 + 姓名 + 生日，生日为空时按姓名 + 年级；空白单元格保留原值；已删除学员跳过），
  返回 `[created, updated, skipped, failures]`。
- 控制器把每条失败（行、姓名、原因）列进 flash：明细列表由 `FlashDetails`（plain Ruby in app/models）
  存进 `Rails.cache`，flash 只带 `details_token`——cookie session 在 ~4KB 就会溢出；
  `admin/shared/_alert` 把它渲染成可滚动列表。
- 「在班学员管理」与「未入班学员跟进」共用同一个只读「详情」抽屉（`Admin::StudentsController#drawer`）：外壳含身份条、概览、
  锚点与只读「学员信息」档案/排除记录，内部用三个嵌套 turbo-frame 并行懒加载 `klass_history`、`exam_history`、
  `communication_history`（传 `embedded=1` 去掉重复学员头；成绩收集页的沟通抽屉仍用独立模式）；
  学员编辑表单拆为独立按需加载的「编辑」抽屉（`Admin::StudentsController#edit` / `edit.html.erb`，列表行仅未删除学员暴露入口），
  两个接口都沿用 `editable_students` 范围，越权 404；编辑抽屉可携带 `from=follow_up`，表单保存后跳回跟进页并保留筛选；
  新建/导入成功后统一跳到跟进页；`StudentExamHistory` 汇总最近 12 场考试的总分趋势与单科走势
  （`exam_history.html.erb` 用内联 SVG 画折线），班级历史展示在 `_klass_history.html.erb`。
  沟通区块的新建登记通过页面级 modal（`admin/shared/_communication_modal` + `communication_modal_controller.js`）抽离：
  区块内「登记沟通」按钮触发按需加载 `Admin::CommunicationsController#new` 的表单，表单以 `data-turbo-frame` 指向
  `student-communication-frame-*`，保存后只刷新沟通区块并关闭弹窗；表单不再嵌在详情抽屉或成绩沟通抽屉内。

## 老带新推荐（StudentReferral）

- 一名被推荐学员只有一个推荐人，不允许自荐。
- 推荐看板（`Admin::ReferralsController#index`）：统计卡 + top-10 排行 + 被推荐年级分布 + 服务端分页明细表
  （页码窗口 + 每页条数选择器）；可按推荐人年级与 `period`（month/quarter/year）筛选——两者作用于整个看板；
  `name` 搜索模糊匹配推荐人**或**被推荐学员姓名，但**只过滤明细表**，卡片/排行/分布仍按年级+period 口径。
- `#export` 流式输出 `ReferralSheet` xlsx：汇总 sheet 反映年级+period，明细 sheet 额外服从 `name`。

## 操作指南（in-app guide）

- `Admin::GuidesController#show` 用 Redcarpet 在应用内渲染 `docs/user_guide.md`——
  **改动用户可见流程时同步更新该指南**。
- 章节按角色过滤（`GuideDocument`）：在 `##` / `###` 标题正上方放
  `<!-- guide:roles=admin,manager -->`（或 `admin` / `grade_director`）；未标注的标题对所有角色可见，
  子章节继承所在章节的角色。

## UI 约定

- daisyUI + Tailwind v4 + Turbo/Stimulus；共享的 navbar / alert / footer / drawer partial 在
  `app/views/admin/shared/`。
- `search_select_controller.js` 把服务端渲染的 `<select>` 变成搜索框 + 下拉（按 option 文本或 optgroup
  标签过滤，选择后写回 select 并重新派发 `change`）；班级表单用它选教师。
- 班级表单的 年级 / 班型 是按钮样式的 radio（`input.btn` + `aria-label`），
  `student_multiselect_controller.js` 从外层容器被选中的 radio 读年级，而不是 select value。
- 新用户在工作台会看到 新手引导向导（`admin/shared/_guide_wizard` + `guide_wizard_controller.js`），
  完成或跳过前一直显示——按账号记在 `users.guide_completed_at`；步骤来自
  `Admin::DashboardsController#guide_steps`，admin-only 步骤按角色过滤；第 1 步链向学期管理
  （`admin_semesters_path`）。
- 年级主任的首页只渲染 `admin/dashboards/_quick_actions`（快捷操作：班级管理 / 课程日历 / 在班学员管理 /
  未入班学员跟进 / 操作指南和按能力显示的其他入口；年级主任没有统计报表权限，侧边栏与快捷操作都不显示统计报表），
  控制器提前返回，不计算也不展示概览卡、课次进度与最近班级/学员。
- 侧边栏「学员与教师」组拆成两个入口：「在班学员管理」（`/admin/students`）与「未入班学员跟进」
  （`/admin/student_follow_ups`）；新手引导第 3 步的建档 / 导入链接仍指向教师管理，文案引导到「未入班学员跟进」建档或批量导入。
- 侧边栏 系统设置 组：学期管理（仅校区管理员，bootstrap 模式隐藏）、学校管理、年级科目管理、日校管理、
  用户管理。

## Sentry

- 仅 production 生效（`config/initializers/sentry.rb`，DSN 取 Rails credentials 的 `sentry.dsn`，
  不走环境变量）；错误全量 + 10% 事务采样（`traces_sample_rate = 0.1`，不做 profiling）。
- 错误与事务都过 `before_send` / `before_send_transaction` → `app/models/sentry_scrubber.rb`，
  把请求体/查询串/breadcrumb 里命中 name/phone/address/remark/guardian 等字段的值替换成 `[Filtered]`；
  user 只保留 id（`ApplicationController#set_sentry_user`）。
- **新增学员/监护人类字段时确认命中 `SentryScrubber::SENSITIVE_KEY`**。

## 后台任务面板（Mission Control Jobs）

- `gem "mission_control-jobs"` 在 `config/routes.rb` 挂到 `/jobs`；
  `config/application.rb` 设 `config.mission_control.jobs.base_controller_class = "JobsController"`
  并关闭引擎自带 HTTP Basic auth，面板复用应用登录。
- `JobsController < ApplicationController` 加 `require_super_admin` before_action
  （非 `Current.user.super_admin?` 重定向 `main_app.root_path`），引擎每个控制器都继承它。
- **不要依赖引擎自带认证——它保持关闭**。
- 生产显示 solid_queue 队列库；开发/测试用 async Active Job adapter，面板列不出队列。
