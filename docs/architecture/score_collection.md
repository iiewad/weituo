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
- 学员为每科填「分数 + 满分」，可填总分（学员自填，不再按各科相加）与年级排名（均选填）。

## 收集配置（ExamFullScore）

- `exam_full_scores`：每场考试按 grade × subject 存一个录入满分和可选的折算满分，决定满分。
- 一旦该考试有任何配置：平板/修正表单只显示该学员年级配置过的科目，满分自动带出且锁定
  （提交上来的 full_score 被忽略），未配置的科目不再收集；没有任何配置的旧考试退回「100 / 120 / 150 单选」。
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
- 某科分数/满分都清空即删除该科；学员升年级后保留 `exam_records.grade_id` 快照。

## 后台管理

- `Admin::ExamsController`（列表 `view_exam_scores`）：新建/改名/删除/设为当前——admin 管全部；
  年级主任只能管覆盖了自己授权年级的考试（列表与成绩页也只显示这批考试）；manager 只读；
  `activate!` 按覆盖年级逐年级替换当前考试；校区级口令仍 `manage_exams` admin-only。
- `Admin::ExamScoresController`（`view_exam_scores`，admin/manager/年级主任按 `allowed_grade_ids` 过滤；
  `edit_exam_scores`（admin + 年级主任）可修正，manager 只读）以「在班 roster LEFT JOIN 成绩」呈现进度与明细：
  - 列表支持姓名 / 年级 / 班型 / 录入状态 / 班级筛选；
  - 各科列头可按分数排序（升序 / 降序 / 取消，按年级分组且未录排后）；
  - 班级选项取考试所属学期里 `visible_klasses` 可见的班级，越权或跨学期的 id 直接忽略；
  - 修正抽屉的表单提交在 Turbo Frame 内，`update` 用 Turbo Stream 只替换 `exam_score_row_<id>`
    （`_row.html.erb`）并更新 `#flash`，校验失败则替换抽屉 frame 保持打开；独立编辑页仍走 HTML 跳转。
- 成绩页支持按收集配置生成导入模板（`ExamScoreImportSheet`，只列名单年级配置的科目、带出已录成绩；
  年级主任的模板只含自己分管的学员）与批量导入（`ExamScoreImport`，按年级 + 姓名/重名序号匹配，
  只更新填了分数的科目，复用 `ExamScoreSubmission`）。
- `ExamScoreSheet` 导出 xlsx；删学期连带删该学期考试与成绩；科目被成绩引用时不能删除。
