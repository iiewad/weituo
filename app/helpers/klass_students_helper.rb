module KlassStudentsHelper
  STATUS_BADGES = {
    "in" => [ "在班", "badge-soft badge-success" ],
    "out" => [ "退课", "badge-soft badge-warning" ],
    "transfer" => [ "转出", "badge-soft badge-neutral" ]
  }.freeze

  # 报名状态徽章文案：预留表「进班」列与其它页面共用同一套口径
  def klass_student_status_meta(klass_student)
    return [ "无报名记录", "badge-ghost" ] if klass_student.nil?
    return [ "已移出", "badge-soft badge-neutral" ] if klass_student.archived_at.present?

    STATUS_BADGES.fetch(klass_student.status, [ klass_student.status, "badge-ghost" ])
  end
end
