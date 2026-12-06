class Exam < ApplicationRecord
  belongs_to :campuse
  belongs_to :semester
  belongs_to :created_by, class_name: "User", optional: true

  has_many :exam_records, dependent: :destroy
  has_many :exam_scores, through: :exam_records
  has_many :exam_full_scores, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: [ :campuse_id, :semester_id ] }
  validate :semester_belongs_to_campuse

  after_save :apply_current_flag
  # 新考试沿用上一场考试的默认满分，避免每场都重新录一遍
  after_create :copy_full_scores_from_previous_exam

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # 每个校区通过 exams.current 标记唯一确定当前收集的考试（与学期同一套做法）
  def self.current(campuse_id)
    where(campuse_id: campuse_id, current: true).first
  end

  def activate!
    update!(current: true)
  end

  # [[grade_id, subject_id] => full_score]，表单渲染前一次查出传给视图
  def full_score_map
    exam_full_scores.pluck(:grade_id, :subject_id, :full_score)
      .each_with_object({}) { |(grade_id, subject_id, full_score), map| map[[ grade_id, subject_id ]] = full_score }
  end

  def full_score_for(grade_id, subject_id)
    full_score_map[[ grade_id.to_i, subject_id.to_i ]]
  end

  # 第二个满分（折算目标），没配置返回 nil
  def converted_full_score_for(grade_id, subject_id)
    exam_full_scores.find_by(grade_id: grade_id, subject_id: subject_id)&.converted_full_score
  end

  def full_scores_configured?
    full_score_map.any?
  end

  # 平板/修正表单只展示配置了默认满分的科目；没填满分的科目直接不出现
  # 没有配置默认满分时退回校区全部科目，保持旧考试的录入方式
  def subjects_for(grade_id)
    return campuse.subjects.order(:code, :name) unless full_scores_configured?

    campuse.subjects.where(id: exam_full_scores.where(grade_id: grade_id).select(:subject_id)).order(:code, :name)
  end

  # 本场考试的应录名单：该学期在班学员，加上已经提交过成绩的学员
  # （学员提交后退课/转出时成绩仍要能在后台看到，不能从名单里消失）
  def cohort
    base = Student.active.where(campuse_id: campuse_id)
    in_class = base.where(id: KlassStudent.active.joins(:semester_klass)
      .where(semester_klasses: { semester_id: semester_id }, status: "in")
      .select(:student_id))
    recorded = base.where(id: exam_records.select(:student_id))

    base.where(id: in_class.select(:id)).or(base.where(id: recorded.select(:id)))
  end

  private
    def copy_full_scores_from_previous_exam
      source = Exam.where(campuse_id: campuse_id).where.not(id: id)
        .order(created_at: :desc, id: :desc).first
      return if source.nil?

      source.exam_full_scores.find_each do |row|
        exam_full_scores.create!(grade_id: row.grade_id, subject_id: row.subject_id, full_score: row.full_score)
      end
    end

    def apply_current_flag
      return unless current?

      campuse.exams.where.not(id: id).update_all(current: false)
    end

    def semester_belongs_to_campuse
      return if campuse.blank? || semester.blank?

      errors.add(:semester_id, "与校区不一致") if semester.campuse_id != campuse_id
    end
end
