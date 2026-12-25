# 跨班补课：学员在同年级、同科目的另一个班补一节课（可跨班型）。
# 只在补课班级留一条补课记录，不写入该班报名（不入班）。
# 前提：学员原班对应课次已经标记为缺课 / 事假 / 病假，源班考勤本身不再改动。
class MakeupAttendance < ApplicationRecord
  SOURCE_STATUSES = %w[absent personal_leave sick_leave].freeze

  belongs_to :semester_klass
  belongs_to :course
  belongs_to :student
  belongs_to :source_semester_klass, class_name: "SemesterKlass"
  belongs_to :source_course, class_name: "Course", optional: true
  belongs_to :created_by, class_name: "User", optional: true

  validates :student_id, uniqueness: { scope: :course_id, message: "本课次已登记补课" }
  validates :remark, length: { maximum: 500 }
  validate :course_belongs_to_klass
  validate :course_started
  validate :student_not_enrolled_here
  validate :source_klass_available
  validate :source_lesson_missed

  before_validation :assign_source_semester_klass

  # 展示用补课时间：优先取登记的补课日期时间，未填写时退回到补课课次的日期与时段
  def makeup_time_label(short: false)
    return makeup_at.strftime(short ? "%m-%d %H:%M" : "%Y-%m-%d %H:%M") if makeup_at.present?
    return nil unless course&.start_date

    date = course.start_date.strftime(short ? "%m-%d" : "%Y-%m-%d")
    slot = course.effective_time_slot
    return date if slot.blank?

    time = short ? slot.start_time.strftime("%H:%M") : slot.label
    "#{date} #{time}"
  end

  private
    def assign_source_semester_klass
      return if semester_klass.blank? || student.blank?

      candidates = KlassStudent.active
        .joins(:semester_klass)
        .where(student_id: student_id, status: "in")
        .where(semester_klasses: {
          campuse_id: semester_klass.campuse_id,
          semester_id: semester_klass.semester_id,
          grade_id: semester_klass.grade_id,
          subject_id: semester_klass.subject_id
        })
        .where.not(semester_klass_id: semester_klass.id)
        .order(:semester_klass_id)
        .includes(semester_klass: { courses: :attendances })
        .to_a
      return if candidates.empty?

      selected = if course.present?
        candidates.find do |candidate|
          source_course = candidate.semester_klass.courses.find { |item| item.seq == course.seq }
          next false unless source_course

          attendance = source_course.attendances.find { |item| item.klass_student_id == candidate.id }
          attendance&.status.in?(SOURCE_STATUSES)
        end
      end
      selected ||= candidates.first
      self.source_semester_klass = selected.semester_klass
      self.source_course = course.present? ? selected.semester_klass.courses.find_by(seq: course.seq) : nil
    end

    def course_belongs_to_klass
      return if course.blank? || semester_klass.blank?

      errors.add(:course, "不属于当前班级") unless course.semester_klass_id == semester_klass.id
    end

    def course_started
      errors.add(:course, "尚未开课") if course.present? && !course.started?
    end

    def student_not_enrolled_here
      return if student.blank? || semester_klass.blank?

      if KlassStudent.active.exists?(semester_klass_id: semester_klass.id, student_id: student_id, status: "in")
        errors.add(:student, "已在本班，无需登记补课")
      end
    end

    def source_klass_available
      return if student.blank? || semester_klass.blank?
      return if source_semester_klass.present?

      errors.add(:student, "不在同年级、同科目的其他班级中")
    end

    def source_lesson_missed
      return if source_semester_klass.blank?

      if source_course.blank?
        errors.add(:student, "原班没有对应课次，不能登记补课")
        return
      end

      source_ks = source_semester_klass.klass_students.find_by(student_id: student_id)
      attendance = source_course.attendances.find_by(klass_student_id: source_ks&.id)
      return if attendance&.status.in?(SOURCE_STATUSES)

      errors.add(:student, "原班该课次不是缺课 / 事假 / 病假，不能登记补课")
    end
end
