# AGENTS.md

This file provides guidance to the AI agent when working with code in this repository.

维护规则：本文件只放速览与命令；模块级细节写进 `docs/architecture/*.md`（索引见文末），不要往这里回贴长段。
**单行不超过约 500 字符**——超长行会被工具逐行截断，历史上已两次把截断标记写回本文件造成内容丢失。

## Stack

- Rails 8.1 / Ruby 3.3.14, MySQL, Hotwire (Turbo + Stimulus), Tailwind CSS via tailwindcss-rails with daisyUI, importmap JS (no JS bundler build step).
- Search: ransack (`@q = Model.ransack(params[:q])`) — models must declare `ransackable_attributes` / `ransackable_associations` explicitly (see `Student`, `SemesterKlass`). Pagination: kaminari (`.page(params[:page])`). State machines: aasm.
- Background jobs, cache and Action Cable are database-backed (solid_queue / solid_cache / solid_cable) against the production databases.

## Commands

- Setup: `bin/setup` (idempotent: bundle install, `db:prepare`, then starts `bin/dev`; `--skip-server`, `--reset`).
- Dev server: `bin/dev` (Rails + Tailwind watcher via `Procfile.dev`; new styles will not appear without the watcher).
- Full local checks: `bin/ci` (see `config/ci.rb`: rubocop, bundler-audit, importmap audit, brakeman, `bin/rails test`, test-env `db:seed:replant`).
- Tests: `bin/rails test` (Minitest + `fixtures :all`). Single file: `bin/rails test test/models/semester_test.rb[:18]`. Authenticated controller tests use `sign_in_as(users(:one))` from `test/test_helpers/session_test_helper.rb`.
- Done bar: run the relevant test files (e.g. `bin/rails test test/models/reservation_test.rb`) and `bin/rubocop` before calling a change done; the full suite / `bin/ci` only when asked.
- Lint: `bin/rubocop` — rubocop-rails-omakase defaults, no overrides. Security: `bin/bundler-audit`, `bin/importmap audit`, `bin/brakeman`.
- Data preflight: `bin/rails data:integrity` (duplicate business keys / orphan rows) — run before adding unique indexes/FKs in production.
- One-off CSS build: `bin/rails tailwindcss:build`; the Dockerfile runs `assets:precompile` for production.
- CI: `.github/workflows/ci.yml` runs `bin/ci` on PRs and pushes to `main` (MySQL 8, `RAILS_ENV=test`); a green run on `main` triggers CD.
- Deploy: Kamal; `cd.yml` deploys the exact CI-verified commit. Do not push to `main` casually. Aliases: `bin/kamal console|shell|logs|dbc`.

## Architecture

辅导学校管理后台。Root 是 `admin/dashboards#index`，几乎所有路由都在 `namespace :admin`
（`config/routes.rb`）；只有 session、passwords 和 `/up` 公开。

- 域链条：`School`（登录壳）→ `Campuse`（校区，**完全数据隔离**）→ `Semester`（`seq` 排序，
  `current` 每校区恰好一个）→ `SemesterKlass`（班级 = semester+phase+grade+subject+genre+seq）
  → `Course`（课次）→ `Attendance`（每课次 × 每个 `KlassStudent`）。模型细节、管理人动态口径、
  开课/改期规则 → `docs/architecture/domain_model.md`。
- 权限：`User` → `UserCampuse`（role `admin`/`manager`/`grade_director` + JSON `grade_ids`/`genre_ids`）→ `Campuse`；
  `AdminAccess`（`app/models/admin_access.rb`）是请求级权限对象（`AdminController#access`），
  拥有 `can?` 与共享 scope。年级主任槽位唯一、归属同步与审计管线 → `docs/architecture/access_control.md`。
- 请求上下文：`Current.campuse` / `Current.school` / `Current.semester` 由
  `AdminController#set_current_context` 填充；学期只随「切换到下学期」（`SemesterSwitchService`，
  仅紧邻下学期 + 结学期检查）与超级管理员回退变化。
  列表页范围 `campuse_semester_klasses`、跨学期 id 直达 `campuse_klasses`、
  运营写入 `campuse_writable_klasses`（仅当前学期）；写入按 `SemesterWritePolicy` 分级：
  历史锁定只读（超管可临时解锁更正 2h：考勤/成绩/名单/补课/排课字段/排除审批/沟通，删除与结构仍禁，全程审计）/ 当前全量（已有学员后结构字段在模型、编辑与批量编辑锁定） /
  下学期准备类（开班、复制（源可为当前或历史）、预留、校历、年级科目、排课调整（编辑与批量编辑的教师/教室/时段/上课日/序号，已有学员的结构字段拒绝；空班可完整编辑班级信息）、
  未开课班的预分班名单增删、删空准备班）/ 更晚未来只读，
  违规抛 `SemesterWritePolicy::Denied` 转中文 alert（`handle_semester_write_denied`）
  → `docs/architecture/request_context.md`。
- 考勤状态机（aasm）：`Attendance` 8 状态；退课/转出是报名级操作，考勤格只改单格状态；
  矩阵格**不预渲染操作卡**，点开时才从 `#card` 拉进共享浮层；转班同序号对齐、反向转班按快照恢复；
  跨班补课 `MakeupAttendance` 不写补课班报名 → `docs/architecture/attendance.md`
  （操作员视角 walkthrough：`docs/attendance_operations/README.md`）。
- 报表与预留：`StatementReport` / `StatisticsReport` / `GradeReport` 都是 app/models 里的 plain Ruby 类，
  导出走 caxlsx sheet 类；`reserve` 只写 `Reservation` 不进班；升年级由 `GradePromotion` 年度批次
  （`/admin/grade_promotion` 预览+确认执行，campuse×学年唯一幂等，写 `grade_promotion` 审计）完成；学员年级与班级年级一致才可进班；
  下学期意向与新学员预登记走 `StudentIntention` + `StudentIntentionService`（`upsert` / `convert` / `pre_register`，
  转预留与预登记都生成下学期待分班预留）；特殊学员排除 `StudentExclusion` 只影响统计口径 → `docs/architecture/reporting_reservations.md`。
- 成绩收集：平板免登录 `/score_entry`（校区口令），当前考试按年级独立；`ExamFullScore` 收集配置决定
  科目与满分/折算；提交经 `ExamScoreSubmission` + `lock_token` 乐观锁
  → `docs/architecture/score_collection.md`。
- MCP：`POST /mcp`（官方 `mcp` gem），`McpToken` 绑定账号+校区只存摘要；38 个只读工具只薄封装现有报表口径，
  调用写 `mcp_calls` 审计 → `docs/architecture/mcp.md`（使用说明 `docs/mcp_usage.md`）。
- 手机端：独立 `/m`（`Mobile::` 控制器继承对应 `Admin::`），布局只用 WeUI + 手写 mobile.css，
  与桌面控制器隔离 → `docs/architecture/mobile.md`。
- Excel / 导入 / 推荐看板 / 操作指南 / UI 约定 / Sentry / Mission Control Jobs
  → `docs/architecture/excel_and_misc.md`。
- 用户可见流程变更时同步更新 `docs/user_guide.md`（`Admin::GuidesController#show` 会渲染它，
  章节用 `<!-- guide:roles=... -->` 按角色过滤）。

## Architecture docs

`docs/architecture/README.md` 是索引：domain_model / access_control / request_context / attendance /
reporting_reservations / score_collection / mcp / mobile / excel_and_misc。

## Gotchas

- After a migration that adds or removes columns, restart `bin/dev`: the running Puma caches each model's column list (`Unknown column ... in 'field list'`). A fresh `bin/rails runner` process confirms the schema is fine.
- Archived enrollments: `KlassStudent` has **no `default_scope`**. The `klass_students` associations and the `active` scope exclude `archived_at` rows; use `all_klass_students` / `archived_klass_students` / `.unscoped` when needed (e.g. restoring a removed enrollment). Add `.active` to direct `KlassStudent.where(...)` queries that should ignore removed students.
- `Current.campuse` / `Current.school` / `Current.semester` are per-request — scope admin queries by these, never by all of the user's campuses.
- `Campuse` is the intentional model name (misspelled singular): table `campuses`, join model `UserCampuse`, routes `campuses`. Do not rename or "fix" it.
- All UI copy is Chinese — keep new views, notices, and labels in Chinese.
- Auth is Rails 8 cookie-session auth via the `Authentication` concern: every controller requires login unless it declares `allow_unauthenticated_access`.
- Local MySQL: socket `/tmp/mysql.sock`, user root, no password (`weituo_development` / `weituo_test`). Production uses separate cache/queue/cable databases from `*_DATABASE_URL` secrets (`.kamal/secrets`); `config/database.yml` declares `migrations_paths` (`db/cache_migrate` 等) but those dirs don't exist yet — create them if you add migrations for those databases.
- `config/deploy.yml` runs Solid Queue inside Puma (`SOLID_QUEUE_IN_PUMA`) on a single web host; recurring jobs in `config/recurring.yml`.
- `node_modules/` is NOT gitignored — `node_modules/daisyui` is committed, so npm upgrades produce large diffs.
- daisyUI is vendored in three places — keep all in sync when upgrading: tracked `node_modules/daisyui`; standalone bundles `app/assets/tailwind/daisyui.mjs` + `daisyui-theme.mjs` (loaded via `@plugin` in `app/assets/tailwind/application.css` because the Tailwind standalone CLI can't resolve npm packages); `vendor/javascript/daisyui.js` pinned by `config/importmap.rb` (not imported anywhere).
- `app/assets/builds/*` and `public/assets` are gitignored — generated, never committed.
- `db/seeds.rb` deletes ALL business data (users/sessions included) then seeds 1 campus (4 semesters, 3rd current; grades 7–9; 数/英/物/化; all 5 genres; 45 classes/semester; 270 students = 90/grade, incl. 5 duplicate-name experiment groups). Logins (password `password`): `admin`, `manager`, `user7`–`user9` (TG/JY), `user7s`–`user9s` (XZ/XQ/CC). Aborts in production. `bin/ci` runs `env RAILS_ENV=test bin/rails db:seed:replant`.
- Work lands directly on `main` (no PR flow); pushing triggers deploy after CI — never push without an explicit request. Commit messages are short, often Chinese.
