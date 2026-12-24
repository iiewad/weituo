module Admin::StudentsHelper
  def student_list_return_path(from, params = {})
    case from.to_s
    when "follow_up" then admin_student_follow_ups_path(params)
    when "duplicates" then admin_duplicate_students_path(params)
    else admin_students_path(params)
    end
  end

  def student_list_return_label(from)
    case from.to_s
    when "follow_up" then "未入班学员跟进"
    when "duplicates" then "重名检查"
    else "在班学员管理"
    end
  end

  def student_drawer_id(student)
    "drawer-student-#{student.id}"
  end

  def student_drawer_frame_id(student)
    "student-drawer-frame-#{student.id}"
  end

  def student_edit_drawer_id(student)
    "drawer-student-edit-#{student.id}"
  end

  def student_edit_frame_id(student)
    "student-edit-frame-#{student.id}"
  end

  def student_klass_history_frame_id(student)
    "student-klass-history-frame-#{student.id}"
  end

  def student_exam_history_frame_id(student)
    "student-exam-history-frame-#{student.id}"
  end

  def student_communication_frame_id(student)
    "student-communication-frame-#{student.id}"
  end

  # 成绩历史展板的折线图：只用数值数组，空数据给出占位文案
  def exam_score_sparkline(values, width: 320, height: 80, css_class: "w-full text-primary")
    values = Array(values).map { |value| value.to_d }
    return tag.p("暂无成绩", class: "py-6 text-center text-xs text-base-content/40") if values.empty?

    padding = 6
    min, max = values.minmax
    span = max - min
    span = BigDecimal("1") if span.zero?
    step = values.size > 1 ? (width - padding * 2).to_d / (values.size - 1) : 0

    coords = values.each_with_index.map do |value, index|
      x = padding + step * index
      y = (max - value) / span * (height - padding * 2) + padding
      [ x.to_f.round(1), y.to_f.round(1) ]
    end
    line = coords.map { |x, y| "#{x},#{y}" }.join(" ")
    area = "#{coords.first[0]},#{height - padding} #{line} #{coords.last[0]},#{height - padding}"
    dots = coords.map { |x, y| tag.circle(cx: x, cy: y, r: 2.5, fill: "currentColor") }

    content_tag(:svg, safe_join([
      tag.polyline(points: area, fill: "currentColor", opacity: "0.10", stroke: "none"),
      tag.polyline(points: line, fill: "none", stroke: "currentColor", "stroke-width": 2,
        "stroke-linejoin": "round", "stroke-linecap": "round"),
      *dots
    ]), viewBox: "0 0 #{width} #{height}", class: css_class, role: "img",
      aria: { label: "成绩趋势" })
  end

  # 单科最近一次相对上次的走势：↑ 进步 / ↓ 退步 / — 持平
  def exam_score_trend_icon(trend)
    paths = {
      up: "M4.5 15.75l7.5-7.5 7.5 7.5",
      down: "M19.5 8.25l-7.5 7.5-7.5-7.5",
      flat: "M5 12h14"
    }
    return content_tag(:span, "", class: "inline-block h-4 w-4") if trend.blank?

    colors = { up: "text-success", down: "text-error", flat: "text-base-content/30" }
    content_tag(:svg, tag.path("stroke-linecap": "round", "stroke-linejoin": "round", d: paths.fetch(trend.to_sym, paths[:flat])),
      xmlns: "http://www.w3.org/2000/svg", class: "h-4 w-4 #{colors.fetch(trend.to_sym, "text-base-content/30")}",
      fill: "none", viewBox: "0 0 24 24", stroke: "currentColor", "stroke-width": 2,
      role: "img", aria: { label: { up: "进步", down: "退步", flat: "持平" }.fetch(trend.to_sym, "无变化") })
  end
end
