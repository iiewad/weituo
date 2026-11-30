class Reservation < ApplicationRecord
  belongs_to :student
  belongs_to :semester
  belongs_to :subject
  belongs_to :grade
  # 预留时可以不指定教师，生成分班时再选
  belongs_to :teacher, optional: true
  belongs_to :source_semester, class_name: "Semester", optional: true
  belongs_to :source_semester_klass, class_name: "SemesterKlass", optional: true
  belongs_to :semester_klass, class_name: "SemesterKlass", optional: true

  # 尚未生成下学期班级
  scope :pending, -> { where(semester_klass_id: nil) }
  scope :generated, -> { where.not(semester_klass_id: nil) }

  # 预留表排序：目标学期（新的在前）、年级、科目、班型、教师、学员
  scope :ordered_by_target, -> {
    left_joins(:semester, :grade, :subject, :teacher)
      .order("semesters.seq DESC, grades.level, subjects.id, reservations.genre, reservations.teacher_id, students.name, reservations.id")
  }

  validates :genre, inclusion: { in: SemesterKlass::GENRE_MAP.values }
  validates :student_id, uniqueness: { scope: [ :semester_id, :subject_id ], message: "该学员已预留该学期同科目" }

  def self.ransackable_attributes(auth_object = nil)
    [ "semester_id", "source_semester_id", "grade_id", "subject_id", "genre", "teacher_id" ]
  end

  def self.ransackable_associations(auth_object = nil)
    [ "student" ]
  end

  def generated?
    semester_klass_id.present?
  end

  # 可修改的目标年级：来源班级还在时为来源年级或升一年级，否则不限（均限学员所在校区）
  def editable_grades
    grades = student&.campuse&.grades || Grade.none
    source = source_semester_klass
    return grades.order(:level) if source.blank?

    ids = [ source.grade_id ]
    next_grade = grades.find_by(level: source.grade.level + 1)
    ids << next_grade.id if next_grade
    grades.where(id: ids).order(:level)
  end

  # 班级管理页专用：student.campuse.grades 与 source_semester_klass.grade 已预加载时，
  # 纯内存算出可改年级，避免浮卡逐格查询。需要 Relation 的调用方继续用 editable_grades。
  def editable_grade_list
    grades = student&.campuse&.grades
    return [] if grades.blank?

    ordered = grades.sort_by(&:level)
    source = source_semester_klass
    return ordered if source.blank?

    ids = [ source.grade_id ]
    next_grade = ordered.find { |grade| grade.level == source.grade.level + 1 }
    ids << next_grade.id if next_grade
    ordered.select { |grade| ids.include?(grade.id) }
  end

  # 生成的班级沿用来源班级的阶段
  def phase
    source_semester_klass&.phase || SemesterKlass::PHASE_PREFIX.keys.first
  end

  # 生成分班时的分组：同一组的预留学员会进入同一个下学期班级
  def group_key
    [ semester_id, grade_id, subject_id, genre, phase, teacher_id ]
  end

  # 分组的稳定字符串标识，用于表单字段名（如 groups[<key>][teacher_id]）与前端匹配
  def group_key_string
    group_key.map { |value| value.nil? ? "" : value }.join("-")
  end
end
