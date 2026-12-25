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
  `communication_history`（传 `embedded=1` 去掉重复学员头）；
  学员编辑表单拆为独立按需加载的「编辑」抽屉（`Admin::StudentsController#edit` / `edit.html.erb`，列表行仅未删除学员暴露入口），
  两个接口都沿用 `editable_students` 范围，越权 404；编辑抽屉可携带 `from=follow_up`，表单保存后跳回跟进页并保留筛选；
  新建/导入成功后统一跳到跟进页；`StudentExamHistory` 汇总最近 12 场考试的总分趋势与单科走势
  （`exam_history.html.erb` 用内联 SVG 画折线），班级历史展示在 `_klass_history.html.erb`。
  桌面端沟通登记统一到 `/admin/communications/:student_id` 工作台（`Admin::CommunicationsController#timeline`），并以页面级超大右侧
  drawer 呈现：`admin/shared/_communication_drawer`（`data-controller="communication-drawer"` + `turbo-frame#communication-workspace-frame`，
  宽 `min(96vw, 1440px)`、左侧圆角与阴影、`role="dialog" aria-modal="true"`，`drawer-side z-[60]` 盖过普通详情抽屉）挂在在班学员页、
  未入班跟进页、成绩收集页与沟通台账页。抽屉打开时用 `<template data-communication-drawer-target="skeleton">` 显示骨架并设置 `aria-busy`，
  加载后聚焦面板；支持 Esc 关闭、Tab 焦点陷阱与关闭后焦点归还触发按钮，遮罩 / 关闭按钮走 `requestClose()` 派发可取消的
  `communication-drawer:before-close`（打开前为 `before-open`）；底部保留 `#communication-workspace-toggle` 与已有详情抽屉兼容。
  各入口用 `communication-drawer-trigger` 派发 `communication-drawer:open { url }` 事件（URL 由 `communication_workspace_url` 生成，
  仅销售上下文追加 `note_type=sales`，成绩页另带 `exam_id` 与 `exam_record_id`）；关闭后保留原页面、筛选、滚动位置与已打开的详情抽屉；
  直接访问仍渲染完整独立页面。
  工作台（`timeline.html.erb`）在抽屉内锁定 `h-dvh` 视口高度，内部两栏各自滚动：左侧主区 + 右侧登记栏（`24–30rem`，窄屏登记栏在前）。
  顶部合并学员身份、管理人与计数摘要，`_overview_summary` 输出 `#communication-overview-summary`（沟通记录 / 班级 / 参加考试数量 +
  `admin/students/_overview_chips` 概览）。`load_overview_context` 只做轻量查询（`KlassStudent.active` 计数、当前学期排除与最近 12 场考试
  `total_score` / `grade_rank` pluck）；左主区 `turbo-frame#communication-main-pane`（`_main_pane`）含 **沟通记录 / 成绩 / 档案与考勤** 三个
  `PANE_TABS` 页签与（时间线时）`nav[aria-label='沟通记录类型']` 全部 / 家校沟通 / 销售沟通页签。`_pane_timeline` 渲染 `_notes`；
  `pane=exam` 才构建 `StudentExamHistory` 并渲染 `admin/exam_scores/_exam_history_board`（`_pane_exam`）；`pane=profile` 才查询完整排除记录、
  `StudentKlassHistory` 与 recent_absences（`_pane_profile`）。页签和记录类型链接带 `data-turbo-stream="true"`，保留 `embedded`、
  `note_type=sales`、显式 `record_type`、`exam_id` 与 `exam_record_id`；`timeline` 遇 Turbo Stream 请求由 `pane_streams` 原地替换
  `communication-main-pane`、`communication-overview-summary`，并 update 表单隐藏字段 `communication-record-type-field`
  （`_record_type_input`），不触碰登记表单与成绩登记区。
  右登记栏先放第 1 步 `#exam-score-entry`（仅带入合法 `exam_id` 且 `@score_exam_writable` 时，按需加载嵌套
  `drawer_admin_exam_score_path(exam, student, workspace: 1, embedded: 1)`，保存成绩由 `Admin::ExamScoresController#update` 的 Turbo Stream
  刷新成绩表单、明细行 `exam_score_row_<id>`、已加载的 `exam-score-history-<id>` 与 `communication-workspace-flash`）再放第 2 步
  `#communication-form`，其内 `_form_panel` 用 `turbo-frame#communication-form-frame` 包裹标题与表单。表单重设计为：时间与家长同一行、
  四张图标分段 radio 卡片选择沟通方式（默认微信，`communication_channel_icon`）、关联成绩整行、带色点标签的三段自动增高 textarea、
  评价 / 意向为带色卡片：家校沟通含空白选项 `暂不评价`（空值 radio 默认选中；`CommunicationNote` 的 `score` 经 `normalizes` 归一为 blank）
  与 0-5 六档；销售沟通只提供 有意向 / 无意向 / 待定 三档，默认选中「待定」，无空白选项（`intention` 为空时在模型校验前归一为 pending）。
  底部吸底保存条带 `Ctrl/⌘ + Enter` 提示。`communication_notes.note_type` 区分 `home_school`（默认）与 `sales`；家校三段为
  学生存在的问题 / 家长的反馈 / 学校处理方案、评价 `SCORES` 0-5 六档；销售三段为 学员情况 / 家长需求与顾虑 / 跟进计划、意向
  `SALES_INTENTIONS`（interested / not_interested / pending；旧 high / medium / low 与空意向由 `NormalizeSalesIntentions` 迁移归一）；
  意向为 `not_interested` 时额外必填「意见反馈」（`feedback`，仅该意向保留，切到其他意向或家校时清空，时间线卡片作为第四块展示）；
  交叉填写校验失败；`score` 可空而销售 `intention` 始终有值。
  家校未评价（进行中）记录可编辑（本人或管理员 / 经理），填写任一评分即锁定；销售沟通保存后即锁定。除超级管理员（`access.admin?`）外
  锁定记录不可编辑或删除；`_notes` 计算 `can_edit` / `can_delete` 隐藏按钮，`editable_note` 对非超管锁定记录 404，删除仅超级管理员。
  预警只认家校 1-2；台账「仅看沟通预警」取最近家校评价 1-5，0 档与空（进行中）不预警；未入班跟进页所有统计、最近沟通、姓名颜色与
  `intention` 筛选只取 `note_type=sales`（历史空值由迁移归一为待定，展示与筛选统一按待定处理）；其余入口（学员列表、详情、家校台账、`/m`、MCP）只看 `.home_school`。
  工作台表单模式由 `@note_type` 决定（新建取 `note_type`，编辑取记录类型），记录列表由 `@record_type` 过滤（`all` / `home_school` / `sales`，
  缺省回退 `@note_type`）；显式 `record_type` 通过 `_record_type_input` 隐藏字段、编辑 / 取消 / 删除链接与 create / update / destroy 重定向保留，
  `exam_id` 同样透传；编辑忽略篡改的 `note_type`，跟进页详情抽屉 `from=follow_up` 透传到 `communication_history` 使其触发销售模式。
  嵌入表单以 `data-turbo-stream="true"` 提交；create / update / destroy 成功时 `prepare_workspace_after_mutation` 重置到时间线，
  `render_mutation_success_streams` 替换 4 个目标：`communication-workspace-flash`、`communication-overview-summary`、
  `communication-main-pane`（新 / 修改记录带 `data-focus-note`，由 `communication_workspace_controller.js` 滚动并播放 `.wt-note-focus` 高亮）、
  `communication-form-frame`（恢复空白表单）。销售记录变更时额外 replace `student-follow-up-latest-note-<student_id>`
  （`admin/student_follow_ups/_latest_note_cell`）同步跟进页行内最近沟通与意向；成功流不包含 `#exam-score-entry` / 成绩表单 frame，
  因此保留未保存的成绩输入。校验失败返回 422 流，只 replace `communication-form-frame` 并保留已填内容与错误提示；非 Turbo Stream 请求仍走
  原 HTML 重定向 / 422 整页渲染。编辑态 `data-editing-note-id` + `[data-editing-banner]` 显示「正在编辑 YYYY-MM-DD 的记录」和取消链接，
  主区对应 `li#note-:id` 加 `.wt-note-editing`；`communication_workspace_controller.js` 还负责未保存草稿标记（`[data-communication-workspace-dirty-badge]`）、
  textarea 自动增高、`Ctrl/⌘ + Enter` 提交、提交时禁用按钮并显示「保存中…」、编辑定位 / 高亮与取消清除、保存后 `data-focus-note` 定位、
  关闭 / 遮罩 / Esc / 切换学员 / 切换编辑 / 取消前的未保存确认（监听 `communication-drawer:before-close` / `before-open` 与表单切换链接）、
  空状态 `focusForm()` 聚焦表单、独立页面主区流式链接 `history.replaceState` 同步 URL，以及包装 `turbo:before-stream-render` 的 render
  在相关目标替换后调度状态同步。旧 `Admin::CommunicationsController#new`、modal partial 与 modal JS 已移除；手机端 `/m` 学员详情仍使用
  独立表单（只读写家校沟通）。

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
- 年级主任首页由 `GradeDirectorOverview`（`app/models/grade_director_overview.rb`）汇总四张概览卡：
  待补课、预警、换班（转出）、纯新（前三次课）；控制器提前返回，不计算管理员的全校统计、课次进度与最近班级/学员，
  仍渲染 `admin/dashboards/_quick_actions`（年级主任没有统计报表/教师管理/使用指引，不弹新手引导）。
  - 范围固定为当前校区、当前学期、授权年级的在册在班学员（`Student.active` + 当前学期可见班 `status = in`）；
    无当前学期或授权年级为空时 `available?` 为 false，页面显示无当前学期提示但保留快捷操作。
  - 待补课：当前学期在班考勤只统计请假状态 `personal_leave/sick_leave`（单纯 `absent` 缺课与 `filled` 已补课不入列）；
    并用 `MakeupAttendance` 按 `[student_id, source_course_id]` 排除已完成跨班补课的请假，仅保留待补课记录，卡内展示待补课人数与次数。
  - 预警：取每名学员最新一条 `home_school` 沟通（`recent` 按 `happened_at DESC, id DESC`）并按 `WARNING_LIST_SCORE_RANGE` 保留 1–5 档；
    销售沟通、0 档与空评分不触发，最近一次改评后旧预警自动消失；卡片头部展示 1–5 档各档人数。
  - 换班（转出）：当前学期可见班中报名 `status = transfer` 的学员；目标班优先取源报名考勤上的
    `transfer_target_klass_id` 指针（按 `courses.seq DESC, updated_at DESC` 取最近），缺失时回退到目标报名
    `transfer_source_klass_id` 匹配；显示原班 → 目标班与日期，目标未知显示「目标班未知」。
  - 纯新：`GradeReport.new(..., semester_id: 当前学期, apply_exclusions: false).category_student_ids[:new]`
    与当前在班学员交集；按 `courses.start_date, seq` 取最早三次已开课考勤且排除 `status = transfer_in`，
    前三次含缺课/事假/病假标「前三次有缺勤」并优先，无已开课次显示「尚未开课」。
  - 每卡展示全部记录（不截断），卡片固定高度 `h-[32rem]`、标题固定、列表内部 `wt-scroll` 滚动；学员姓名用 `admin/shared/drawer`
    懒加载详情抽屉，drawer/frame id 由 `Admin::DashboardsHelper` 按 section 生成避免同页重复。视图 partial 为
    `admin/dashboards/_overview_card` 及各 `_overview_<section_key>`。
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
