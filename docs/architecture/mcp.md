# MCP 报表接口

面向 Agent 的只读数据接口。使用说明见 `docs/mcp_usage.md`。

## 入口与鉴权

- `POST /mcp`（Streamable HTTP，官方 `mcp` gem，`McpController`）。
- `McpToken` 绑定「账号 + 校区」，只存 SHA256 digest，在账号页创建/吊销。
- `McpApi::Context` 从令牌推导 `AdminAccess` 与统计学期。

## 工具

- `McpApi::Tools::*` 只做薄封装 `StatisticsReport` / `StatementReport` / `GradeReport`——
  **新增报表工具时不要复制口径计算**。
- 9 个统计报表工具：`get_context` / `get_report_summary` / `get_report_breakdown` /
  `get_category_students` / `get_class_reservations` / `get_unreserved_students` /
  `get_semester_trend` / `get_reservation_pipeline` / `export_report`。
- 30 个运营只读工具（校务配置：学期/年级科目/日校/用户；教师列表/详情/工作量；推荐看板；
  学员查询/画像/出勤/课表；班级列表/详情/考勤矩阵/考勤导出；课次列表/课次考勤；
  考勤汇总/缺课/明细/补课；预留明细；排除名单；考试列表/考试成绩明细/学员成绩历史）。
- 两类工具挂在同一个 `POST /mcp` 上（`get_context` 共用，共 38 个）；旧的 `POST /mcp/operations`
  保留为兼容别名。
- `search_students` 的 `status`（`all` / `in_class` / `out_class` / `not_in_class` / `deleted`）沿用旧口径：
  `not_in_class` 仅排除当前学期有在班 / 退课 / 转出报名的学员，不等同于桌面「未入班学员跟进」页
  （后者含本学期退课 / 转出 / 归档学员）。
- 另提供 `weituo://metrics` 口径资源与两个分析 Prompt。

## 导出与审计

- 导出文件写 `Rails.cache` 后返回 15 分钟有效的签名下载链接（`GET /mcp/downloads/:token`）。
- 每次工具调用经 `MCP.configure` instrumentation 写入 `mcp_calls` 审计；
  `McpCallCleanupJob` 每天清理 90 天前的记录。
