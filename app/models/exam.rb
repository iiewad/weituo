class Exam < ApplicationRecord
  belongs_to :campuse
  belongs_to :semester
  belongs_to :created_by, class_name: "User", optional: true

  has_many :exam_records, dependent: :destroy
  has_many :exam_scores, through: :exam_records

  validates :name, presence: true, uniqueness: { scope: [ :campuse_id, :semester_id ] }
  validate :semester_belongs_to_campuse

  after_save :apply_current_flag

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # 每个校区通过 exams.current 标记唯一确定当前收集的考试（与学期同一套做法）
  def self.current(campuse_id)
    where(campuse_id: campuse_id, current: true).first
  end

  def activate!
    update!(current: true)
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
    def apply_current_flag
      return unless current?

      campuse.exams.where.not(id: id).update_all(current: false)
    end

    def semester_belongs_to_campuse
      return if campuse.blank? || semester.blank?

      errors.add(:semester_id, "与校区不一致") if semester.campuse_id != campuse_id
    end
end
