module KlassStudentsHelper
  STATUS_BADGES = {
    "in" => [ "在班", "badge-soft badge-success" ],
    "out" => [ "退课", "badge-soft badge-warning" ],
    "transfer" => [ "转出", "badge-soft badge-neutral" ]
  }.freeze

  STUDENT_TAG_META = {
    new: { label: "纯新", color: "secondary", title: "此前任何学期都没有入班记录" },
    expand: { label: "拓科", color: "success", title: "上学期在读、本班科目是这学期新报的（上学期未读本科目）" },
    return: { label: "回流", color: "warning", title: "此前上过课，上学期缺席，本学期回归" },
    old: { label: "老生", color: "primary", title: "上学期也在同科目班级上课" }
  }.freeze

  # 报名状态徽章文案：预留表「进班」列与其它页面共用同一套口径
  def klass_student_status_meta(klass_student)
    return [ "无报名记录", "badge-ghost" ] if klass_student.nil?
    return [ "已移出", "badge-soft badge-neutral" ] if klass_student.archived_at.present?

    STATUS_BADGES.fetch(klass_student.status, [ klass_student.status, "badge-ghost" ])
  end

  def student_tag_meta(tag)
    STUDENT_TAG_META.fetch(tag)
  end
end
