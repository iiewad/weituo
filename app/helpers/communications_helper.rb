module CommunicationsHelper
  CHANNEL_ICON_PATHS = {
    "wechat" => "M20.25 8.511c.884.284 1.5 1.128 1.5 2.097v4.286c0 1.136-.847 2.1-1.98 2.193-.34.027-.68.052-1.02.072v3.091l-3-3c-1.354 0-2.694-.055-4.02-.163a2.115 2.115 0 01-.825-.242m9.345-8.334a2.126 2.126 0 00-.476-.095 48.64 48.64 0 00-8.048 0c-1.131.094-1.976 1.057-1.976 2.192v4.286c0 .837.46 1.58 1.155 1.951m9.345-8.334V6.637c0-1.621-1.152-3.026-2.76-3.235A48.455 48.455 0 0011.25 3c-2.115 0-4.198.137-6.24.402-1.608.209-2.76 1.614-2.76 3.235v6.226c0 1.621 1.152 3.026 2.76 3.235.577.075 1.157.14 1.74.194V21l4.155-4.155",
    "phone" => "M2.25 6.75c0 8.284 6.716 15 15 15h2.25a2.25 2.25 0 002.25-2.25v-1.372c0-.516-.351-.966-.852-1.091l-4.423-1.106c-.44-.11-.902.055-1.173.417l-.97 1.293c-.282.376-.769.542-1.21.38a12.035 12.035 0 01-7.143-7.143c-.162-.441.004-.928.38-1.21l1.293-.97c.363-.271.527-.734.417-1.173L6.963 3.102a1.125 1.125 0 00-1.091-.852H4.5A2.25 2.25 0 002.25 4.5v2.25z",
    "meeting" => "M15 19.128a9.38 9.38 0 002.625.372 9.337 9.337 0 004.121-.952 4.125 4.125 0 00-7.533-2.493M15 19.128v-.003c0-1.113-.285-2.16-.786-3.07M15 19.128v.106A12.318 12.318 0 018.624 21c-2.331 0-4.512-.645-6.374-1.766l-.001-.109a6.375 6.375 0 0111.964-3.07M12 6.375a3.375 3.375 0 11-6.75 0 3.375 3.375 0 016.75 0zm8.25 2.25a2.625 2.625 0 11-5.25 0 2.625 2.625 0 015.25 0z",
    "other" => "M8.625 12a.375.375 0 11-.75 0 .375.375 0 01.75 0zm0 0H8.25m4.125 0a.375.375 0 11-.75 0 .375.375 0 01.75 0zm0 0H12m4.125 0a.375.375 0 11-.75 0 .375.375 0 01.75 0zm0 0h-.375M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
  }.freeze

  # 沟通方式图标：文字标签始终在旁边，图标仅作视觉区分，对读屏隐藏
  def communication_channel_icon(channel, size: 16, css_class: nil)
    path = CHANNEL_ICON_PATHS.fetch(channel.to_s, CHANNEL_ICON_PATHS["other"])
    content_tag(:svg, tag.path("stroke-linecap": "round", "stroke-linejoin": "round", d: path),
      xmlns: "http://www.w3.org/2000/svg", width: size, height: size, viewBox: "0 0 24 24",
      fill: "none", stroke: "currentColor", "stroke-width": 1.8, class: css_class,
      "aria-hidden": "true")
  end

  # 评价色：0 不需要预警（灰）/ 1 红 / 2 紫 / 3 黄 / 4 绿 / 5 蓝（与业务给定的评价标准一致）
  SCORE_COLOR_STYLES = {
    0 => "background-color: #f3f4f6; color: #4b5563; border-color: #e5e7eb;",
    1 => "background-color: #fee2e2; color: #991b1b; border-color: #fecaca;",
    2 => "background-color: #f3e8ff; color: #6b21a8; border-color: #e9d5ff;",
    3 => "background-color: #fef9c3; color: #854d0e; border-color: #fef08a;",
    4 => "background-color: #dcfce7; color: #166534; border-color: #bbf7d0;",
    5 => "background-color: #dbeafe; color: #1e40af; border-color: #bfdbfe;"
  }.freeze

  SCORE_TEXT_COLORS = {
    1 => "#991b1b",
    2 => "#6b21a8",
    3 => "#854d0e",
    4 => "#166534",
    5 => "#1e40af"
  }.freeze

  def communication_score_badge(score, css_class: "badge badge-sm")
    return tag.span(CommunicationNote::IN_PROGRESS_LABEL, class: "#{css_class} badge-ghost") if score.nil?

    value = score.to_i
    label = CommunicationNote::SCORES.fetch(value, CommunicationNote::IN_PROGRESS_LABEL)
    tag.span("#{value} · #{label}", class: css_class, style: SCORE_COLOR_STYLES.fetch(value, ""))
  end

  def communication_score_color(score)
    SCORE_TEXT_COLORS.fetch(score.to_i, "inherit")
  end

  # 销售意向配色：高=绿 / 中=蓝 / 低=红 / 待定=黄
  INTENTION_COLOR_STYLES = {
    "high" => "background-color: #dcfce7; color: #166534; border-color: #bbf7d0;",
    "medium" => "background-color: #dbeafe; color: #1e40af; border-color: #bfdbfe;",
    "low" => "background-color: #fee2e2; color: #991b1b; border-color: #fecaca;",
    "pending" => "background-color: #fef9c3; color: #854d0e; border-color: #fef08a;"
  }.freeze

  INTENTION_TEXT_COLORS = {
    "high" => "#166534",
    "medium" => "#1e40af",
    "low" => "#991b1b",
    "pending" => "#854d0e"
  }.freeze

  def sales_intention_badge(intention, css_class: "badge badge-sm")
    return tag.span(CommunicationNote::IN_PROGRESS_LABEL, class: "#{css_class} badge-ghost") if intention.blank?

    label = CommunicationNote::SALES_INTENTIONS.fetch(intention.to_s, intention.to_s)
    tag.span(label, class: css_class, style: INTENTION_COLOR_STYLES.fetch(intention.to_s, ""))
  end

  def sales_intention_color(intention)
    INTENTION_TEXT_COLORS.fetch(intention.to_s, "inherit")
  end

  def communication_exam_score_text(value)
    return "—" if value.blank?

    number_with_precision(value, precision: 2, strip_insignificant_zeros: true)
  end

  # 沟通登记工作台地址（/admin/communications/:student_id），超大抽屉按需加载
  def communication_workspace_url(student, embedded: true, exam_record_id: nil, exam_id: nil, focus: nil, note_type: nil)
    query = {}
    query[:embedded] = "1" if embedded
    query[:exam_record_id] = exam_record_id if exam_record_id.present?
    query[:exam_id] = exam_id if exam_id.present?
    query[:focus] = focus if focus.present?
    if note_type.present? && note_type.to_s != CommunicationNote::DEFAULT_NOTE_TYPE
      query[:note_type] = note_type
    end
    admin_communication_timeline_path(student, query)
  end

  def communication_exam_record_option(record)
    parts = [ record.exam&.name, record.exam&.semester&.name ]
    parts << (record.total_score.present? ? "总分 #{communication_exam_score_text(record.total_score)}" : "未录总分")
    parts.compact.join(" · ")
  end
end
