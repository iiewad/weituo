# 阶段 5 P1：下学期续报意向（学员 × 目标学期 × 科目）。
# 只登记意向、不占用预留；「转预留」通过 StudentIntentionService 生成 Reservation。
class StudentIntention < ApplicationRecord
  INTENTIONS = {
    "pending" => "待定",
    "continue" => "续报",
    "discontinue" => "不续报"
  }.freeze

  belongs_to :student
  belongs_to :campuse
  belongs_to :source_semester, class_name: "Semester"
  belongs_to :target_semester, class_name: "Semester"
  belongs_to :subject
  belongs_to :updated_by, class_name: "User", optional: true

  validates :intention, inclusion: { in: INTENTIONS.keys }
  validates :student_id, uniqueness: { scope: [ :target_semester_id, :subject_id ],
    message: "该学员下学期同科目意向已存在" }

  scope :for_next_semester, ->(campuse_id) {
    current = Semester.effective_current(campuse_id)
    target = current&.related_next_semester
    target ? where(target_semester_id: target.id) : none
  }

  def self.intention_label(value)
    INTENTIONS.fetch(value.to_s, "待定")
  end

  def continue?
    intention == "continue"
  end

  def discontinue?
    intention == "discontinue"
  end

  # 目标学期已有的同 学员×科目 预留（「已转预留」判定）
  def reservation
    return nil if student_id.blank? || target_semester_id.blank? || subject_id.blank?

    Reservation.find_by(student_id: student_id, semester_id: target_semester_id, subject_id: subject_id)
  end
end
