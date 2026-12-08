class ExamScore < ApplicationRecord
  belongs_to :exam_record
  belongs_to :subject

  validates :score, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :full_score, numericality: { greater_than: 0 }, allow_nil: true
  validates :subject_rank, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :score_not_greater_than_full_score
  validate :subject_belongs_to_exam_campuse

  private
    def score_not_greater_than_full_score
      return if score.blank? || full_score.blank?

      errors.add(:score, "不能大于满分") if score > full_score
    end

    def subject_belongs_to_exam_campuse
      return if subject.blank? || exam_record.blank?

      errors.add(:subject_id, "不属于当前校区") if subject.campuse_id != exam_record.exam.campuse_id
    end
end
