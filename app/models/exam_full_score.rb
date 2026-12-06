# 一场考试里某个年级某科目的默认满分：平板与后台修正都按它带出满分，学员不可改。
class ExamFullScore < ApplicationRecord
  belongs_to :exam
  belongs_to :grade
  belongs_to :subject

  validates :full_score, numericality: { greater_than: 0 }
  # 第二个满分可留空；填了才按比例折算成绩
  validates :converted_full_score, numericality: { greater_than: 0 }, allow_nil: true
  validates :subject_id, uniqueness: { scope: %i[exam_id grade_id] }
  validate :grade_and_subject_belong_to_exam_campuse

  private
    def grade_and_subject_belong_to_exam_campuse
      return if exam.blank?

      errors.add(:grade_id, "不属于当前校区") if grade.present? && grade.campuse_id != exam.campuse_id
      errors.add(:subject_id, "不属于当前校区") if subject.present? && subject.campuse_id != exam.campuse_id
    end
end
