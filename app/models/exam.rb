class Exam < ApplicationRecord
  EXAM_TYPES = {
    "weekly" => "周测",
    "monthly" => "月考",
    "midterm" => "期中",
    "final" => "期末",
    "other" => "其它"
  }.freeze

  belongs_to :campuse
  belongs_to :semester
  belongs_to :created_by, class_name: "User", optional: true

  has_many :exam_records, dependent: :destroy
  has_many :exam_scores, through: :exam_records
  has_many :exam_full_scores, dependent: :destroy
  has_many :exam_grade_currents, dependent: :destroy

  validates :name, presence: true
  validates :exam_type, inclusion: { in: EXAM_TYPES.keys }
  validate :semester_belongs_to_campuse
  validate :covered_grades_belong_to_campuse
  validate :name_unique_within_covered_grades

  # 新考试沿用上一场考试的默认满分，避免每场都重新录一遍
  after_create :copy_full_scores_from_previous_exam

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def exam_type_label
    EXAM_TYPES[exam_type]
  end

  # 考试覆盖的年级：管理员新建默认全校，年级主任只覆盖授权年级
  def covered_grade_ids
    Array(grade_ids).map(&:to_i).uniq
  end

  def covered_grades
    return Grade.none if campuse.blank?

    campuse.grades.where(id: covered_grade_ids).order(:level, :name)
  end

  def covered_grade_names
    covered_grades.pluck(:name)
  end

  # 当前考试按年级各自独立：同校区同一年级的当前考试唯一
  def current_grade_ids
    exam_grade_currents.map(&:grade_id)
  end

  def current?
    current_grade_ids.any?
  end

  def current_for?(grade_id)
    current_grade_ids.include?(grade_id.to_i)
  end

  def activate!
    unless SemesterWritePolicy.operational?(semester)
      raise SemesterWritePolicy::Denied.new(
        semester, requirement: :operational,
        message: "只能将当前学期的考试设为当前考试，#{SemesterWritePolicy.message_for(semester, requirement: :operational)}"
      )
    end

    transaction do
      covered_grade_ids.each do |grade_id|
        ExamGradeCurrent.where(campuse_id: campuse_id, grade_id: grade_id).delete_all
        exam_grade_currents.create!(campuse_id: campuse_id, grade_id: grade_id)
      end
    end
  end

  def self.current_for(campuse_id, grade_id)
    ExamGradeCurrent.includes(:exam).find_by(campuse_id: campuse_id, grade_id: grade_id)&.exam
  end

  def self.current_exams(campuse_id)
    where(id: ExamGradeCurrent.where(campuse_id: campuse_id).select(:exam_id))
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
  def subjects_for(grade_id)
    campuse.subjects.where(id: exam_full_scores.where(grade_id: grade_id).select(:subject_id)).ordered
  end

  # 本场考试的应录名单：考试覆盖年级里、该学期在班的学员，加上已经提交过成绩的学员
  # （学员提交后退课/转出时成绩仍要能在后台看到，不能从名单里消失）
  def cohort
    base = Student.active.where(campuse_id: campuse_id)
    in_class = base.where(grade_id: covered_grade_ids)
      .where(id: KlassStudent.active.joins(:semester_klass)
        .where(semester_klasses: { semester_id: semester_id }, status: "in")
        .select(:student_id))
    # 已录学员按成绩单的年级快照判断：学员升年级后历史成绩仍留在这场考试里
    recorded = base.where(id: exam_records.where(grade_id: covered_grade_ids).select(:student_id))

    base.where(id: in_class.select(:id)).or(base.where(id: recorded.select(:id)))
  end

  private
    def copy_full_scores_from_previous_exam
      source = Exam.where(campuse_id: campuse_id).where.not(id: id)
        .order(created_at: :desc, id: :desc).first
      return if source.nil?

      # 只沿用本场考试覆盖年级的配置，避免把别的年级带进来
      source.exam_full_scores.where(grade_id: covered_grade_ids).find_each do |row|
        exam_full_scores.create!(grade_id: row.grade_id, subject_id: row.subject_id, full_score: row.full_score)
      end
    end

    def semester_belongs_to_campuse
      return if campuse.blank? || semester.blank?

      errors.add(:semester_id, "与校区不一致") if semester.campuse_id != campuse_id
    end

    def covered_grades_belong_to_campuse
      return if campuse.blank?

      ids = covered_grade_ids
      errors.add(:grade_ids, "至少覆盖一个年级") if ids.empty?
      return if ids.empty?

      errors.add(:grade_ids, "包含不属于当前校区的年级") if campuse.grades.where(id: ids).count != ids.size
    end

    # 同名考试只要覆盖年级有交集就算重复
    def name_unique_within_covered_grades
      return if name.blank? || campuse.blank? || semester.blank? || covered_grade_ids.empty?

      conflict = Exam.where(campuse_id: campuse_id, semester_id: semester_id)
        .where.not(id: id).where(name: name)
        .any? { |other| (other.covered_grade_ids & covered_grade_ids).any? }
      errors.add(:name, "在本年级已存在同名考试") if conflict
    end
end
