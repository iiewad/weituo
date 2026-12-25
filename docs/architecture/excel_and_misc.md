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
  桌面端沟通登记统一到 `/admin/communications/:student_id` 工作台（`Admin::CommunicationsController#timeline`），
  并以页面级超大右侧 drawer 呈现：`admin/shared/_communication_drawer`（`data-controller="communication-drawer"` +
  `turbo-frame#communication-workspace-frame`，宽 `min(96vw, 1720px)`，`drawer-side z-[60]` 盖过普通详情抽屉）
  挂在在班学员页、未入班跟进页、成绩收集页与沟通台账页；各入口（含在班学员列表操作列「登记沟通」、未入班跟进行内「登记沟通」（`note_type=sales`）、成绩页操作列「登记」）用 `communication-drawer-trigger` 派发
  `communication-drawer:open { url }` 事件（URL 由 `communication_workspace_url` 生成，仅销售上下文追加 `note_type=sales`，成绩页另带 `exam_id` 与 `exam_record_id`），控制器按需设置或 `reload()` 工作台地址；关闭 checkbox 后保留原页面、
  筛选、滚动位置与已打开的详情抽屉；直接访问 `/admin/communications/:student_id` 仍渲染完整独立页面。
  工作台在抽屉内锁定 `h-dvh` 视口高度（自定义 CSS 将 `drawer-side` 设为 `overflow: hidden`），只允许内部各栏滚动；
  顶部合并学员身份、管理与计数摘要，并嵌入 `admin/students/_overview_chips` 概览（与学员详情抽屉共用：最近沟通、最近总分 / 最好名次、
  本学期在班数、排除统计口径）。
  下方主网格按「参照区 + 登记区」布局（`timeline.html.erb`）：参照区主面板为成绩历史完整展板 `admin/exam_scores/_exam_history_board`
  （抽取自 `exam_history.html.erb`，含最近 12 场统计、总分 / 单科走势、考试明细）与沟通记录；成绩历史下方依次接 `admin/students/_detail`
  档案与排除记录、`StudentKlassHistory` 班级考勤 / 课次 / 最近缺勤与跨班补课。登记区为右侧表单栏（宽 26–30rem），从成绩页进入时
  （`exam_id` 通过校区与名单校验，且 `@score_exam_writable`）依次渲染第 1 步 `#exam-score-entry`（按需加载
  `drawer_admin_exam_score_path(exam, student, workspace: 1, embedded: 1)`，保存成绩后由 Turbo Stream 原地刷新表单、成绩历史、明细行与
  `communication-workspace-flash`）和第 2 步 `#communication-form`；工作台内嵌时成绩表单用紧凑头部（状态徽章、已录进度、总分）与吸底保存条。
  断点：`2xl`（≥1536px）三栏并排——成绩历史｜沟通记录｜登记栏；`lg`/`xl`（1024–1535px）左列上下两行（成绩历史 / 沟通记录）、登记栏跨两行；
  窄屏单列堆叠且登记栏 `order-1` 在参照区之前（先成绩后沟通）。沟通记录用单列全宽卡片替代旧 daisyUI 左右交错 timeline
  （`admin/communications/_notes`：左侧评价色圆点竖线、卡片内 `_note_body` 头部日期时间与徽章、关联成绩独立块 + 科目分数网格、
  三段内容分块、记录人），内嵌时列表头 `sticky top-0` 固定在滚动栏顶部，`scroll-mt-16` 避开吸顶表头。表单用 `@container`
  容器查询在窄栏内改为两列紧凑布局。
  `admin/communications/_form_panel` 用 `turbo-frame#communication-form-frame` 包住标题与表单，默认展示「登记沟通」；
  记录「编辑」是 `data-turbo-frame="communication-form-frame"` 链接，加载 `edit` 返回同一 frame 并就地切换为「编辑沟通」，
  不另开编辑抽屉；评价单选位于表单最后（`_form.html.erb`）；`communication_notes.note_type` 区分 `home_school`（默认，家校沟通）与 `sales`（销售沟通，未入班跟进行内「登记沟通」以 `note_type=sales` 打开同一工作台）。
  家校沟通三段为 学生存在的问题 / 家长的反馈 / 学校处理方案，评价为 `CommunicationNote::SCORES` 0-5 六档；销售沟通三段为 学员情况 / 家长需求与顾虑 / 跟进计划，评价为意向 `CommunicationNote::SALES_INTENTIONS`（`high` 高意向 / `medium` 中意向 / `low` 低意向 / `pending` 待定），
  两套评价字段互斥（`score` 仅家校、`intention` 仅销售，交叉填写校验失败）。`score` / `intention` 均可空且无默认值，
  留空表示本轮沟通仍在进行（标签「进行中」，`IN_PROGRESS_LABEL`）；`locked?` 在家校看是否已填 0-5 评分、在销售看是否已填意向，空白为假。
  未评价（进行中）记录按原规则可编辑（本人登记，或管理员 / 经理任意记录）；填写任一评分 / 意向即锁定，除超级管理员（`access.admin?`）外不可编辑或删除：
  `_notes` 按 `locked?` 与 `access.admin?` 计算 `can_edit` / `can_delete` 隐藏按钮，`editable_note` 对非超级管理员的锁定记录抛
  `ActiveRecord::RecordNotFound`（`edit` / `update` 返回 404）；删除仍仅超级管理员，`timeline` 按该权限传 `deletable` 隐藏按钮，
  `destroy` 非超级管理员重定向回工作台并 alert。预警口径：`warning?` 只认家校 1-2（销售永不预警）；台账「仅看沟通预警」取最近一次家校评价，1-5 入列（`warning_student_ids`），
  0（不需要预警）与空（进行中）均不预警、不入列；`StudentListFilters#normalize_communication_score` 接受 0-5（空白 / 非法值按「全部」），
  最近一次评价筛选含 0 档并按精确评分匹配（空 / 进行中不匹配任何评分档）。
  未入班跟进页面只按销售沟通统计：联系状态 / 已联系 / 未联系、最近沟通、姓名颜色与意向筛选均只取 `note_type = sales` 记录；筛选参数 `intention`（`normalize_sales_intention`，接受 `high/medium/low/pending`，空白 / 非法值按「全部」），空意向（进行中）不匹配任何意向档。
  其余所有入口均只看家校沟通：在班学员列表评价筛选与姓名颜色、学员详情抽屉概览与 `communication_history`、家校台账关键词 / 统计 / 预警 / 最近沟通、手机端 `/m` 学员详情与表单、MCP 两个沟通工具（`list_communication_notes` / `get_student_communications`）都限定 `.home_school`。
  工作台表单模式由 `@note_type` 决定（新建记录取 `note_type`，编辑取记录自身类型），记录列表由 `@record_type` 过滤（`RECORD_TYPES`：`all` / `home_school` / `sales`，缺省或非法值回退到 `@note_type`），`@notes` / `@latest_note` 按 `@record_type` 过滤；
  `timeline` 沟通记录标题右侧渲染三档页签（全部 / 家校沟通 / 销售沟通），默认跟随入口：在班列表、台账、学员详情与成绩页等默认 `home_school`，未入班跟进行内按钮与跟进页详情抽屉（`from=follow_up`）默认 `note_type=sales` / 销售沟通；
  页签链接保留 `embedded=1`、`note_type=sales` 与 `exam_record_id`，成绩工作台另保留 `exam_id`；显式传入的 `record_type` 通过 `_form` 隐藏字段、编辑 / 取消 / 删除链接以及 create / update / destroy 重定向保留（未显式传入时省略以保持既有 URL），`exam_id` 同样通过隐藏字段与编辑 / 删除 / 重定向保留；编辑时忽略篡改的 `note_type`；
  跟进页详情抽屉传 `from=follow_up`，`students/drawer` 的 `communication_history` turbo-frame src 透传该参数，`communication_history` 据此把两个工作台触发链接设为 `note_type=sales`（在班 / 默认入口为 nil，工作台回退到家校沟通）；`StudentListFilters` 的沟通辅助方法均带 `note_type:` 参数（默认 `home_school`）。
  MCP `list_communication_notes` 的 `score` 过滤支持 0-5，空白记录 `score` 返回 `null`、`score_label` 为「进行中」，`warning_only` 仍只取 1-2。校验失败 422 重新渲染完整 `timeline`（`@note` 为已持久化记录，表单栏保持编辑态与错误提示），
  独立页面与超大抽屉一致。抽屉内链接与表单带 `embedded=1`，工作台返回只渲染 `communication-workspace-frame` 内容
  （`layout: false`），表单以 `data-turbo-frame="communication-workspace-frame"` 提交，创建 / 更新 / 删除重定向保留
  `embedded=1` 与销售上下文 `note_type=sales` 并刷新 frame（创建 / 更新带 `#note-:id` 锚点，失败 422 保留输入与错误），独立页面表单目标 `_top`；
  旧 `Admin::CommunicationsController#new`、modal partial 与 modal JS 已移除；手机端 `/m` 学员详情仍使用独立表单（只读写家校沟通）。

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
