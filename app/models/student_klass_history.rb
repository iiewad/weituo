# 学员班级历史与考勤读取：跨学期报名、各状态考勤汇总、缺课课次与最近缺勤 / 请假明细。
class StudentKlassHistory
  RecentAbsence = Struct.new(:attendance, :course, :semester_klass, :makeup_records, keyword_init: true)

  attr_reader :student

  def initialize(student:)
    @student = student
  end

  # 新到旧排序：学期 seq 倒序，同班按学期内班级 seq
  def klass_students
    @klass_students ||= KlassStudent
      .active
      .where(student_id: student.id)
      .includes(semester_klass: [ :semester, :grade, :subject, :teacher ])
      .to_a
      .sort_by { |ks| [ -ks.semester_klass.semester.seq.to_i, ks.semester_klass.seq.to_i ] }
  end

  def attendance_stats
    @attendance_stats ||= begin
      ids = klass_students.map(&:id)
      if ids.empty?
        {}
      else
        Attendance.where(klass_student_id: ids)
          .group(:klass_student_id, :status)
          .count
          .each_with_object({}) do |((klass_student_id, status), count), memo|
            (memo[klass_student_id] ||= {})[status] = count
          end
      end
    end
  end

  # 班级卡片里的缺课明细：按报名记录列出缺课的课次序号
  def absence_courses
    @absence_courses ||= begin
      ids = klass_students.map(&:id)
      if ids.empty?
        {}
      else
        Attendance.where(klass_student_id: ids, status: "absent")
          .joins(:course)
          .order("courses.seq")
          .pluck(:klass_student_id, "courses.seq")
          .each_with_object({}) { |(klass_student_id, seq), memo| (memo[klass_student_id] ||= []) << seq }
      end
    end
  end

  # 最近缺勤 / 事假 / 病假课次，附带该课次已登记的跨班补课去向
  def recent_absences(limit: 10)
    enrollment_ids = klass_students.map(&:id)
    return [] if enrollment_ids.empty?

    attendances = Attendance.where(klass_student_id: enrollment_ids, status: MakeupAttendance::SOURCE_STATUSES)
      .joins(:course, klass_student: :semester_klass)
      .where(semester_klasses: { campuse_id: student.campuse_id })
      .includes(:course, klass_student: { semester_klass: [ :semester, :grade, :subject ] })
      .order(Arel.sql("courses.start_date IS NULL, courses.start_date DESC, courses.seq DESC, attendances.id DESC"))
      .limit(limit)
      .to_a

    course_ids = attendances.map(&:course_id).uniq
    makeups = if course_ids.any?
      MakeupAttendance.where(student_id: student.id, source_course_id: course_ids)
        .includes(:course, semester_klass: [ :grade, :subject ])
        .group_by(&:source_course_id)
    else
      {}
    end

    attendances.map do |attendance|
      RecentAbsence.new(
        attendance: attendance,
        course: attendance.course,
        semester_klass: attendance.klass_student.semester_klass,
        makeup_records: makeups[attendance.course_id] || []
      )
    end
  end
end
