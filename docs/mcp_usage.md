# 统计报表与运营数据 MCP 使用说明

> 适用部署：`https://wt.bcxs.work`
>
> 地址：`https://wt.bcxs.work/mcp`（统计报表 + 运营数据）

---

## 1. 接入前准备

- 地址：`https://wt.bcxs.work/mcp`（40 个工具：统计报表 9 个、运营数据 32 个，`get_context` 共用）
- 运营类工具覆盖：校务配置、教师、推荐、学员、班级、课次、考勤、学员课表、预留明细、排除名单、家校沟通、考试成绩（只读）
- 传输协议：**Streamable HTTP**（无状态；不要选 SSE）
- 认证方式：`Authorization: Bearer wtmcp_...`
- 一个地址、一个令牌即可访问统计报表与运营数据；令牌绑定「账号 + 当前校区」，只读，权限与网页一致。

支持的角色：

| 角色 | 可用能力 |
|---|---|
| 超级管理员 / 管理员 | 全部 40 个工具、导出 |
| 年级主任 | 班级预留、未预留名单、预留管道、学员与班级查询、课次与考勤明细、学员课表、考勤汇总、家校沟通、授权年级的考试与成绩；统计总表 / 分类名单 / 趋势 / 推荐 / 导出会被拒绝 |

---

## 2. 创建访问令牌

1. 登录后台，右上角账号菜单 →「修改密码 / 账号设置」。
2. 找到「MCP 访问令牌」，填写名称（例如 `我的 Claude`）。
3. 点「创建令牌」。
4. 令牌只显示一次，格式类似：

   ```text
   wtmcp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
   ```

   立即复制保存；离开页面后无法再次查看。
5. 令牌绑定创建时所在校区。需要访问另一个校区，请切换校区后再创建一个令牌。
6. 不再使用时在账号页点「吊销」，Agent 立即失效。

---

## 3. 客户端配置

### 3.1 通用远程 MCP 客户端（Cherry Studio / Cursor / Chatwise 等）

- 类型：`Streamable HTTP` / `HTTP`
- URL：`https://wt.bcxs.work/mcp`
- Header：

  ```text
  Authorization: Bearer wtmcp_你的令牌
  ```

不同客户端字段名略有差异，可能是：

```json
{
  "mcpServers": {
    "weituo": {
      "type": "streamable-http",
      "url": "https://wt.bcxs.work/mcp",
      "headers": { "Authorization": "Bearer wtmcp_你的令牌" }
    }
  }
}
```

### 3.2 Claude Desktop（通过 mcp-remote）

```json
{
  "mcpServers": {
    "weituo": {
      "command": "npx",
      "args": ["-y", "mcp-remote", "https://wt.bcxs.work/mcp", "--header", "Authorization: Bearer wtmcp_你的令牌"]
    }
  }
}
```

### 3.3 ChatGPT 自定义连接器

目前只支持 OAuth 的客户端无法直接使用静态 Bearer 令牌，会返回 401。需要后续补 OAuth 2.1。

---

## 4. 快速验证

先发 `initialize`：

```bash
curl -i https://wt.bcxs.work/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -H 'Authorization: Bearer wtmcp_你的令牌' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1"}}}'
```

再调用一个工具：

```bash
curl -i https://wt.bcxs.work/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -H 'Authorization: Bearer wtmcp_你的令牌' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_context","arguments":{}}}'
```

注意：

- 必须带 `Bearer ` 前缀（服务端严格校验）。
- 必须带 `Accept: application/json, text/event-stream`。
- 每个请求都要带令牌，服务端是无状态的，不保存会话。

---

## 5. 可用工具

### 5.1 `get_context`

分析前先调用，获取当前校区、学期、授权年级、科目、班型、角色和口径。

无参数。

### 5.2 `get_report_summary`

统计总表汇总：班级数、基数（科次）、实际预留（科次）、预留率、预留去重人数、分类学期在读人数，以及年级 / 科目 / 班型汇总和纯新 / 拓科 / 回流计数。

| 参数 | 说明 |
|---|---|
| `semester_id` | 学期 id 或 `current`，不传用当前学期 |
| `grade_ids` | 年级 id 数组，不传用账号全部授权年级 |

### 5.3 `get_report_breakdown`

按维度展开统计总表。

| 参数 | 说明 |
|---|---|
| `dimension` | 必填：`subject` / `genre` / `grade` |
| `semester_id` | 可选 |
| `grade_ids` | 可选 |
| `page` / `per_page` | 默认 20，最大 100 |

### 5.4 `get_category_students`

按分类学期列出纯新 / 拓科 / 回流学员。

| 参数 | 说明 |
|---|---|
| `category` | 必填：`new` / `expand` / `return` |
| `semester_id` | 可选 |
| `grade_id` | 可选 |
| `page` / `per_page` | 可选 |

### 5.5 `get_class_reservations`

按班级列出在班人数、预留人数、未预留人数和预留率。

| 参数 | 说明 |
|---|---|
| `semester_id` | 可选 |
| `grade_id` / `subject_id` / `teacher_id` | 可选筛选 |
| `genre` | 可选：`TG` / `JY` / `XZ` / `XQ` / `CC` |
| `page` / `per_page` | 可选 |

### 5.6 `get_unreserved_students`

查看某个班的未预留学员及原因。

| 参数 | 说明 |
|---|---|
| `semester_klass_id` | 必填，来自 `get_class_reservations` |
| `page` / `per_page` | 可选 |

原因包括：

- 下学期未报同科目
- 下学期已退课 / 转出
- 已上课但未达到最少次数
- 已登记预留，待分班
- 暂无下学期

### 5.7 `get_semester_trend`

跨学期看新增 / 拓科 / 回流趋势。

| 参数 | 说明 |
|---|---|
| `grade_ids` | 可选 |
| `from_seq` / `to_seq` | 学期 seq 范围，可选 |
| `page` / `per_page` | 可选 |

### 5.8 `get_reservation_pipeline`

以统计学期的下一学期为目标，查看预留管道。

| 参数 | 说明 |
|---|---|
| `semester_id` | 源学期，可选 |
| `status` | `pending` / `generated` / `all`，默认 `all` |
| `page` / `per_page` | 可选 |

返回按年级 / 科目 / 班型 / 教师分组的待分班与已进班（generated）数量。

### 5.9 `export_report`

生成与网页一致的完整 10 Sheet xlsx，返回 15 分钟有效的下载链接。

| 参数 | 说明 |
|---|---|
| `semester_id` | 可选 |
| `grade_ids` | 可选 |

返回：

```json
{
  "download_url": "https://wt.bcxs.work/mcp/downloads/...",
  "filename": "统计报表-2026秋-XX校区.xlsx",
  "content_type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "expires_in_seconds": 900
}
```

链接过期或缓存失效后，重新调用一次即可。

### 5.10 运营工具

以下工具与统计报表挂在同一地址 `https://wt.bcxs.work/mcp`，共用令牌。

| 工具 | 主要参数 | 返回 |
|---|---|---|
| `get_referral_overview` | `period`、`grade_id` | 推荐总数、推荐人数、本月新增、人均、Top 10 推荐人、被推荐学员年级分布 |
| `get_referral_records` | `period`、`grade_id`、`name`、`page`、`per_page` | 推荐人 / 被推荐学员、双方年级、推荐时间 |
| `export_referral_report` | `period`、`grade_id`、`name` | 15 分钟签名下载链接 |
| `search_students` | `name`、`student_id`、`grade_ids`、`day_school_id`、`status`（`all` / `in_class` / `out_class` / `not_in_class` / `deleted`）、`page`、`per_page` | 学员 id、姓名、年级、日校、管理人、当前学期状态（沿用旧口径：`not_in_class` 不含本学期退课 / 转出 / 归档学员，与桌面「未入班学员跟进」页不同） |
| `get_student_profile` | `student_id` | 基本情况（含管理人）、当前班级、历史班级、出勤汇总、预留、排除、推荐关系 |
| `get_student_attendance` | `student_id`、`semester_id`、`page`、`per_page` | 各状态次数、班级出勤率、最近缺课 |
| `get_student_schedule` | `student_id`、`semester_id`、`page`、`per_page` | 各班级课次日期 / 是否开课 / 考勤状态、跨班补课记录 |
| `list_classes` | `semester_id`、`grade_id`、`subject_id`、`teacher_id`、`genre`、`phase`、`keyword` | 班级、阶段、归属管理人、教师、在班人数、课次进度、预留率 |
| `get_class_detail` | `semester_klass_id`、`status`、`page`、`per_page` | 班级信息、课次、名单（年级 / 日校 / 报名状态） |
| `get_class_attendance` | `semester_klass_id`、`course_id`、`student_id`、`page`、`per_page` | 课次列表、学员×课次考勤矩阵、课次 / 班级出勤汇总、跨班补课 |
| `export_class_attendance` | `semester_klass_id` | 单个班级考勤表 xlsx 的 15 分钟签名下载链接 |
| `list_courses` | `semester_id`、`semester_klass_id`、`grade_id`、`subject_id`、`teacher_id`、`date_from`、`date_to`、`started`、`page`、`per_page` | 课次日期、开课状态、在班人数、考勤汇总 |
| `get_course_attendance` | `course_id` | 单个课次的班级信息、考勤汇总、全班状态、跨班补课 |
| `get_teacher_workload` | `semester_id`、`grade_ids` | 教师班级数、去重学员数、课次进度 |
| `get_attendance_summary` | `semester_id`、`grade_id`、`semester_klass_id` | 各状态次数、出勤率 |
| `get_absentees` | `semester_klass_id`、`course_id` | 缺课 / 事假 / 病假学员与课次 |
| `list_attendances` | `semester_id`、`semester_klass_id`、`course_id`、`student_id`、`status`、`date_from`、`date_to`、`page`、`per_page` | 考勤明细与按状态 / 日期汇总 |
| `list_semesters` | 无 | 学期、序号、是否当前学期、班级数 |
| `list_grade_subjects` | `semester_id` | 年级 × 科目配置与默认课次数 |
| `list_day_schools` | `page`、`per_page` | 日校及授权年级内的学员人数 |
| `list_campus_users` | `status`、`page`、`per_page` | 账号姓名、角色、授权年级 / 班型、存档状态 |
| `list_teachers` | `subject_id`、`status`、`page`、`per_page` | 教师、科目、班级数、去重学员数、课次进度 |
| `get_teacher_detail` | `teacher_id`、`semester_id` | 教师班级、学员数、课次进度与课次日期 |
| `get_makeup_summary` | `semester_id`、`semester_klass_id` | 跨班补课记录：补课班、课次、学员、来源班 |
| `get_reservation_details` | `semester_id`、`status`、`grade_id`、`subject_id`、`teacher_id` | 预留学员明细、待分班 / 已进班状态与缴费标记（`payment_status` 为 unpaid / paid） |
| `list_student_exclusions` | `semester_id`、`status` | 排除学员、原因、审批信息（只读） |
| `list_communication_notes` | `student_id`、`name`、`grade_ids`、`channel`、`score`（0-5，0 为不需要预警）、`warning_only`、`semester_id`、`from_date`、`to_date`、`page`、`per_page` | 家校沟通记录（仅 `home_school`，不含销售沟通）、三段内容、评价（未评价返回 `score: null` / `score_label: "进行中"`）、预警、记录人、关联考试成绩与评价 / 方式分布 |
| `get_student_communications` | `student_id`、`limit` | 单个学员家校沟通历史（仅 `home_school`，不含销售沟通）、最近评价（未评价为「进行中」）、预警状态与评价 / 方式分布 |
| `list_exams` | `semester_id`、`grade_ids`、`page`、`per_page` | 考试、覆盖年级、是否当前考试、应录 / 已录人数、完成率、收集科目 |
| `get_exam_scores` | `exam_id`、`grade_ids`、`klass_id`、`genre_ids`、`name`、`status`、`page`、`per_page` | 应录学员各科分数 / 满分 / 折算成绩 / 日校单科排名、总分、年级排名与录入进度 |
| `get_student_exam_scores` | `student_id`、`limit` | 单个学员最近若干场考试的成绩、总分 / 单科趋势、最好总分与最好年级排名 |

学员、推荐、考勤、教师、成绩类工具只返回姓名和业务状态，不返回手机、监护人联系方式、住址、备注；家校沟通工具会返回三段沟通内容与关联成绩，但不返回监护人联系方式；两个沟通工具只返回家校沟通（`home_school`），未入班跟进池的销售沟通（`sales` / 意向）不通过 MCP 暴露；成绩类工具只读，不能修改分数。校务配置（学期 / 年级科目 / 日校 / 用户）与教师工具要求对应管理权限（管理员 / 主管）；成绩工具要求成绩查看权限（管理员 / 主管 / 年级主任都有），年级主任只能查授权年级的考试与学员；年级主任的班级、课次、学员与考勤同样限定在授权年级内。

---

## 6. 资源与提示词

### 6.1 资源 `weituo://metrics`

返回统计口径字典。Agent 可以直接读取，适合在分析前让模型确认「科次」「分类学期」「排除名单」等定义。

### 6.2 Prompt `renewal_analysis`

可选参数：`semester_id`

固定分析链路：

1. `get_context`
2. `get_report_summary`
3. `get_report_breakdown`
4. `get_class_reservations`
5. `get_unreserved_students`
6. `get_reservation_pipeline`

### 6.3 Prompt `unreserved_followup`

必填参数：`semester_klass_id`

针对一个班级，把未预留学员按原因归类并给出跟进优先级。

---

## 7. 推荐的提问方式

可以直接用自然语言问：

- 「先看一下当前学期各年级续报率，哪个年级最低？」
- 「七年级数学哪个班未预留最多？列出未预留学员和原因。」
- 「近四个学期新增、拓科、回流趋势怎么样？」
- 「现在有哪些待分班的预留？按年级和科目汇总。」
- 「把当前学期统计报表导出来，给我下载链接。」
- 「这个班未预留的学员里，哪些是下学期没报同科目？优先跟进哪些？」
- 「这个月老带新谁推荐最多？」
- 「张同学现在在哪些班？出勤怎么样？」
- 「哪些班还没开课？王老师这学期带了多少人？」
- 「这个班最近缺课最多的是谁？」
- 「这个班每节课的考勤怎么样？谁缺课最多？」
- 「张同学这学期有哪些课、最近一次课是什么时候？」
- 「这周还有哪些课次没开课？」
- 「某天 / 某段时间有哪些学员缺课或请假？」
- 「这学期各年级开了哪些科目、默认几次课？」
- 「张老师这学期带哪些班、上了多少课？」
- 「校区有哪些日校、各有多少学员？」
- 「这学期期中考试各年级录得怎么样了？还差多少人？」
- 「七年级这次考试数学谁考得最好？列出前几名和日校排名。」
- 「张同学最近几次考试成绩怎么样？哪科在进步？」

Agent 会按固定工具链调用；不需要手工拼参数。

---

## 8. 返回格式

所有工具统一返回：

```json
{
  "meta": {
    "campuse": { "id": 1, "name": "XX校区" },
    "semester": { "id": 2, "name": "2026秋", "seq": 2 },
    "role": "manager",
    "filters": { "grade_ids": [7, 8] },
    "reserve_min_attendances": 4,
    "excluded_students": 0,
    "generated_at": "2026-12-03T12:00:00+08:00"
  },
  "data": { "rows": [] },
  "pagination": { "page": 1, "per_page": 20, "total": 0, "pages": 0 },
  "warnings": []
}
```

口径要点：

- 基数和实际预留按「科次」；同一学员同一科目的一期 / 二期只计一次。
- `reserve_count` 是科次；`reserved_person_count` 才是去重人数，两者不能混用。
- 纯新 / 拓科 / 回流按「分类学期」统计，分类学期 = 统计学期的下一学期。
- 已排除学员按统计学期剔除。
- 兴趣班与创新班合并为「兴趣/创新班」。

---

## 9. 限制与排查

| 现象 | 原因 / 处理 |
|---|---|
| 401 | 没带 `Bearer ` 前缀；令牌已吊销 / 过期；令牌来自另一个环境；账号校区授权被移除 |
| 404 | URL 多了尾部 `/`；客户端选了 SSE 而不是 Streamable HTTP；用了 GET；运营工具误连到 `/mcp`（会提示工具不存在） |
| 406 | 缺少 `Accept: application/json, text/event-stream`（主要影响 curl） |
| 429 | 超过 60 次/分钟，稍后重试 |
| `isError: true` | 业务拒绝，例如年级主任调用统计总表；错误原因在 `content[0].text` |
| 导出链接 404 | 超过 15 分钟或缓存被清理；重新调用 `export_report` |
| 数据为空 | 该学期没有报名、筛选年级无数据，或账号没有该年级授权 |

限制：

- 只读，不会修改任何数据。
- 单次最多返回 100 行。
- 令牌只能看创建时绑定校区的数据。
- 每次工具调用都会写入 `mcp_calls` 审计，保留 90 天。