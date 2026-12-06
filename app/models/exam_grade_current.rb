# 按年级的当前考试：同一校区同一年级只保留一场（唯一索引兜底）
class ExamGradeCurrent < ApplicationRecord
  belongs_to :campuse
  belongs_to :grade
  belongs_to :exam

  validates :grade_id, uniqueness: { scope: :campuse_id }
  validate :exam_matches_campuse_and_grade

  private
    def exam_matches_campuse_and_grade
      return if exam.blank? || campuse.blank? || grade.blank?

      errors.add(:exam_id, "不属于当前校区") if exam.campuse_id != campuse_id
      errors.add(:grade_id, "不在考试覆盖的年级里") unless exam.covered_grade_ids.include?(grade_id)
    end
end
