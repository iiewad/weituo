class ExamRecord < ApplicationRecord
  belongs_to :exam
  belongs_to :student
  belongs_to :grade, optional: true

  has_many :exam_scores, dependent: :destroy

  validates :student_id, uniqueness: { scope: :exam_id }
  validate :student_belongs_to_exam_campuse

  def total_score
    exam_scores.sum { |row| row.score.to_d }
  end

  def score_for(subject_id)
    exam_scores.detect { |row| row.subject_id == subject_id }
  end

  private
    def student_belongs_to_exam_campuse
      return if exam.blank? || student.blank?

      errors.add(:student_id, "不属于当前校区") if student.campuse_id != exam.campuse_id
    end
end
