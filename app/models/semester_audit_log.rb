# 学期切换与锁定的审计：切换 / 回退（阶段 2），解锁 / 重锁 / 解锁期写操作（阶段 4）。
# details 存结构化摘要（结学期检查的阻断与覆盖项、回退时的数据计数等）。
class SemesterAuditLog < ApplicationRecord
  EVENTS = {
    "switch" => "切换当前学期",
    "rollback" => "回退当前学期",
    "unlock" => "临时解锁",
    "relock" => "重新锁定",
    "corrected_write" => "解锁期更正",
    "grade_promotion" => "年度升年级执行"
  }.freeze

  belongs_to :campuse
  belongs_to :actor, class_name: "User"
  belongs_to :from_semester, class_name: "Semester", optional: true
  belongs_to :to_semester, class_name: "Semester", optional: true

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def event_label
    EVENTS.fetch(event, event)
  end
end
