module MobileHelper
  # 手机考勤面板里可选的状态（不含转出 / 手动转入，首版不做）
  MARKABLE_STATUSES = %w[normal absent personal_leave sick_leave filled quit rejoin].freeze
  STATUS_LABELS = {
    "normal" => "正常",
    "absent" => "缺课",
    "personal_leave" => "事假",
    "sick_leave" => "病假",
    "filled" => "补课",
    "quit" => "退课",
    "rejoin" => "重新加入"
  }.freeze
  STATUS_STYLES = {
    "normal" => "success",
    "filled" => "success",
    "absent" => "error",
    "personal_leave" => "warning",
    "sick_leave" => "warning"
  }.freeze

  def mobile_status_label(attendance)
    return "未录入" if attendance.nil?

    attendance.status_meta[:name] || attendance.status.humanize
  end

  def mobile_status_style(attendance)
    attendance ? STATUS_STYLES.fetch(attendance.status, "neutral") : "neutral"
  end

  # 由状态机决定当前这一格能改成哪些状态；服务端 mark 仍会二次校验
  def mobile_allowed_statuses(attendance)
    return [] if attendance.nil?

    MARKABLE_STATUSES.select { |status| attendance.public_send("may_mark_#{status}?") }
  end

  def mobile_status_confirm(status)
    case status
    when "quit" then "退课会同时更新报名状态和后续已开课课次，确定退课？"
    when "rejoin" then "重新加入会恢复该学员之后的退课记录，确定恢复？"
    end
  end

  def mobile_date(date)
    date.present? ? date.strftime("%-m月%-d日") : "未开课"
  end

  def mobile_gender_label(student)
    { "male" => "男", "female" => "女" }.fetch(student.gender, student.gender).presence || "—"
  end

  # 班级列表的筛选链接：保留其它维度，传 nil 表示清掉该维度
  def mobile_klass_filter_path(overrides = {})
    filter = (@filter || {}).merge(overrides).compact
    filter.any? ? mobile_semester_klasses_path(filter: filter) : mobile_semester_klasses_path
  end

  # 学员列表的搜索参数：链接切换年级时保留姓名关键字
  def mobile_student_query(name: nil, grade_id: nil)
    { name_cont: name.presence, grade_id_eq: grade_id.presence }.compact
  end
end
