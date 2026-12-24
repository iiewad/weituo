# 架构细节文档索引

从 `AGENTS.md` 拆分出来的模块级实现约束。AGENTS.md 只保留速览，改代码前按需读对应文件。

| 文件 | 内容 |
| --- | --- |
| [domain_model.md](domain_model.md) | School/Campuse/Semester/SemesterKlass/Course/Attendance 链、管理人口径、重名学员合并（StudentMerge）、课次开课与改期、校区字典、学期管理与年级科目矩阵、日校 |
| [access_control.md](access_control.md) | UserCampuse 授权、AdminAccess、年级主任槽位/归属同步管线（SyncRun、审计日志）、权限预览、账号与存档 |
| [request_context.md](request_context.md) | Current 上下文、semester 守卫、campuse_semester_klasses / campuse_klasses / campuse_writable_klasses、页面级学期筛选、视图耦合 |
| [attendance.md](attendance.md) | Attendance 状态机、转班/退课/移出/撤销、考勤矩阵性能约束（共享浮层卡片）、跨班补课 MakeupAttendance |
| [reporting_reservations.md](reporting_reservations.md) | StatementReport、Reservation 与生班、年度升年级批次（GradePromotion）、预留口径、统计报表页签与导出口径、GradeReport、特殊学员排除 |
| [semester_scheduling.md](semester_scheduling.md) | 复制班级 / 冲突检查 / 预留入班共享服务（`SemesterScheduling::`）：预留率口径（仅展示，无阈值门槛）、CopyService、ConflictChecker、PlacementService 类方法 |
| [score_collection.md](score_collection.md) | 成绩收集：平板口令、按年级当前考试、收集配置（满分/折算）、lock_token 提交、后台考试与成绩管理、导入导出 |
| [mcp.md](mcp.md) | MCP Token 与 POST /mcp 的 38 个只读工具、导出签名链接、mcp_calls 审计 |
| [mobile.md](mobile.md) | /m 手机端：布局资源、控制器复用、功能范围 |
| [excel_and_misc.md](excel_and_misc.md) | Excel 导出/导入与 FlashDetails、推荐看板、操作指南角色过滤、UI 约定、Sentry、Mission Control Jobs |

相关既有文档：`docs/user_guide.md`（面向用户）、`docs/attendance_operations/README.md`（考勤操作 walkthrough）、`docs/mcp_usage.md`。
