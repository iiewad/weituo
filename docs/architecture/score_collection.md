# 成绩收集（考试 / 平板录入 / 后台修正）

`AGENTS.md` 架构速览的展开。

## 平板入口

- 固定免登录链接 `/score_entry`（`ScoreEntriesController < ApplicationController`，
  `allow_unauthenticated_access` + `layout "mobile"`）。
- 凭 `campuses.score_entry_pin`（4-8 位数字，admin 在「成绩收集」页维护）进入；改/清空口令立即让已打开的
  平板失效——会话存 `score_entry_campuse_id` + 口令 SHA256 摘要并在每次请求重比。

## 考试的年级独立性

- 当前考试按年级独立（`exam_grade_currents`：同校区同一年级唯一）。
- `exams.grade_ids` 是考试覆盖的年级：管理员新建覆盖全校，年级主任只覆盖授权年级。
- 平板搜索时并集各年级当前考试的应录名单；学员点进去后按自己年级取
  `Exam.current_for(campuse_id, grade_id)`。
- 只列出该考试学期 `status: "in"` 的在班学员，按姓名搜索（同名用年级/日校/日校班级区分，不返回电话）。
- 学员为每个已配置科目填「分数」（满分按收集配置自动带出、锁定），可填日校单科排名、总分（学员自填，不再按各科相加）与年级排名（均选填）。

## 收集配置（ExamFullScore）

- `exam_full_scores`：每场考试按 grade × subject 存一个录入满分和可选的折算满分，决定满分。
- 平板/修正表单只显示该学员年级配置过的科目（`Exam#subjects_for`），满分自动带出且锁定
  （提交上来的 full_score 被忽略），未配置的科目不出现也不收集；没有任何配置时同样不显示任何科目，
  不再退回校区全部科目或「100 / 120 / 150 单选」。成绩明细列、导出、导入模板与 MCP 科目列表同样只取收集配置。
- 配了折算满分时 `ExamScoreSubmission` 按 score × 折算满分 / 录入满分 算出 `exam_scores.converted_score`
  （保留 2 位小数，同时快照 `converted_full_score`）；成绩明细、修正表单与 `ExamScoreSheet` 导出都展示折算成绩。
- 单科排名不由系统计算（`exam_full_scores.ranked` 已移除）：`exam_scores.subject_rank` 是年级管理员按日校口径
  **手工录入**的日校单科排名（正整数），入口为平板录入页、后台修正表单（留空即清除）与成绩导入模板
  （`#{科}日校单科排名` 列，导入时留空保留原值、只有填了分数的那行才写入）；
  列表 / 修正抽屉 / 成绩历史 / 导出展示「日校第 N 名」。
- 配置入口是考试行的「收集配置」（`Admin::ExamFullScoresController`）：管理员看考试覆盖的全部年级，
  年级主任只看覆盖年级 ∩ 授权年级；保存只重建可见年级的配置、其他年级不动，留空即删除该格。
- 新建考试经 `Exam#copy_full_scores_from_previous_exam` 沿用上一场配置。

## 提交与并发（ExamScoreSubmission）

- `ExamScoreSubmission`（app/models，普通 Ruby 类）统一校验与 upsert，平板页和后台修正共用。
- 事务内 `FOR UPDATE` 锁成绩单并比对表单带回的 `lock_token`（打开表单时的 `updated_at`），
  不一致返回「该学员成绩刚被其他人修改」；每次保存都 `touch` 成绩单以推进版本。
- 只接受该学员成绩单年级收集配置过的科目，满分一律按配置校验；未配置的科目直接忽略，没有任何配置时无法提交。
- 某科分数清空即删除该科（批量导入只更新填了分数的科目）；学员升年级后保留 `exam_records.grade_id` 快照。

## 后台管理

- `Admin::ExamsController`（列表 `view_exam_scores`）：新建/改名/删除/设为当前——admin 管全部；
  年级主任只能管覆盖了自己授权年级的考试（列表与成绩页也只显示这批考试）；manager 只读；
  `activate!` 按覆盖年级逐年级替换当前考试；校区级口令仍 `manage_exams` admin-only。
- `exams.exam_type`：固定类型 `weekly` 周测 / `monthly` 月考 / `midterm` 期中 / `final` 期末 / `other` 其它
  （默认 `weekly`，新建与编辑表单可选）。考试列表（含当前考试卡片）展示类型徽标，成绩页副标题也带上类型，
  MCP `list_exams` 返回 `exam_type` 与 `exam_type_label`；迁移按旧考试名称关键词回填类型。
- `Admin::SemesterKlassesController#show` 支持 `?view=scores` 成绩表视图（按钮在班级详情工具栏「考勤表 / 成绩表」，
  需 `view_exam_scores`）：行是班级学员，列是该班学期里覆盖本班年级、且为本班科目配置了收集满分的
  `weekly` 周测（`set_score_table_context` 批量预加载 `exam_full_scores` / `ExamRecord` / `ExamScore`）；
  格子只读显示本班科目原始分，悬停 title / aria-label 带满分、折算分与日校单科排名，未录显示 `—`；
  表头考试名链接 `admin_exam_scores_path(exam, klass_id:)`；没有符合条件的周测时显示空状态，不渲染考勤弹窗与卡片。
- `Admin::ExamScoresController`（`view_exam_scores`，admin/manager/年级主任按 `allowed_grade_ids` 过滤；
  `edit_exam_scores`（admin + 年级主任）可修正，manager 只读）以「在班 roster LEFT JOIN 成绩」呈现进度与明细：
  - 列表支持姓名 / 年级 / 班型 / 录入状态 / 班级筛选；
  - 各科列头可按分数排序（升序 / 降序 / 取消，按年级分组且未录排后）；
  - 班级选项取考试所属学期里 `visible_klasses` 可见的班级，越权或跨学期的 id 直接忽略；
  - 成绩明细行只保留一个「登记」入口，打开共享超大沟通工作台（`communication_workspace_url` 带 `embedded=1`、`exam_record_id` 与 `exam_id`）：工作台 `Admin::CommunicationsController#timeline` 凭 `exam_id` 校验当前校区、年级主任授权年级与考试应录名单；主区默认是沟通记录时间线，页签「成绩」按需加载成绩历史展板、「档案与考勤」按需加载学员档案 / 班级考勤；右侧登记栏（24–30rem，窄屏在最前）依次放第 1 步按需加载 `drawer_admin_exam_score_path(exam, student, workspace: 1, embedded: 1)` 与第 2 步沟通登记，宽屏两栏各自独立滚动；历史学期锁定或无 `edit_exam_scores` 时只显示只读提示。
  - 成绩表单提交在嵌套 Turbo Frame 内；`update` 发现 `turbo_frame_request?` 时用 Turbo Stream 替换 `exam_score_row_<id>`（`_row.html.erb`）。带 `workspace=1` 时还会原地替换成绩表单 frame（刷新 `lock_token` 与已保存分数）、`communication-workspace-flash` 与 `exam-score-history-<id>`（`_exam_history_board.html.erb`，仅在「成绩」页签已加载时存在，其余情况下次切到该页签按需计算）；新建成绩单时再替换沟通表单的 `communication-exam-record-field` 关联成绩下拉，抽屉与沟通表单输入保持不动。校验失败替换表单 frame 并保留工作区标记与原 `lock_token`；独立编辑页仍走 HTML 跳转。
  - 沟通登记提交 / 编辑 / 删除以 Turbo Stream 原地刷新工作台（flash / 概览 / 沟通主区 / 沟通表单），通过隐藏 `exam_id` 保留成绩上下文，且不触碰 `#exam-score-entry` 与成绩表单 frame，所以成绩输入框中尚未保存的输入会保留并可随后继续点「保存成绩」；`timeline` 在带 `exam_id` 且未指定 `exam_record_id` 时自动预选本场成绩单。
- 成绩页支持按收集配置生成导入模板（`ExamScoreImportSheet`，只列名单年级配置的科目、没有配置则不生成科目列，不再生成满分列、带出已录成绩；
  年级主任的模板含授权年级内全部学员，同年级各班型共享、不按管理人区分）与批量导入（`ExamScoreImport`，按年级 + 姓名/重名序号匹配，
  只更新填了分数的已配置科目，满分按配置带出、旧模板里的满分列会被忽略，复用 `ExamScoreSubmission`）。
- `ExamScoreSheet` 导出 xlsx，科目列只取收集配置并集（没有任何配置时不显示科目列）；删学期连带删该学期考试与成绩；科目被成绩引用时不能删除。
