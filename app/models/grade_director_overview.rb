# 年级主任首页概览：缺课/补课、预警、换班（转出）、纯新（前三次课）。
# 统计范围固定为当前校区、当前学期、授权年级内的在班学员；无当前学期时返回不可用。
class GradeDirectorOverview
  ABSENCE_STATUSES = MakeupAttendance::SOURCE_STATUSES
  TRACKED_ABSENCE_STATUSES = (ABSENCE_STATUSES + [ "filled" ]).freeze

  AbsenceRow = Struct.new(
    :student, :missing_count, :makeup_count, :pending_count,
    :latest_attendance, :latest_course, :latest_klass, :cross_makeup_labels,
    keyword_init: true
  ) do
    def pending?
      pending_count.positive?
    end
  end

  WarningRow = Struct.new(:student, :note, keyword_init: true)

  TransferMove = Struct.new(:source_klass, :target_klass, :happened_on, keyword_init: true)
  TransferRow = Struct.new(:student, :moves, keyword_init: true) do
    def latest_on
      moves.first&.happened_on
    end
  end

  LessonLog = Struct.new(:seq, :status, :start_date, :klass, keyword_init: true)
  NewStudentRow = Struct.new(:student, :lessons, :klass_names, keyword_init: true) do
    def attention?
      lessons.any? { |lesson| lesson.status.in?(MakeupAttendance::SOURCE_STATUSES) }
    end
  end

  Section = Struct.new(:key, :title, :hint, :count, :rows, :stats, keyword_init: true)

  def initialize(campuse:, semester:, grade_ids:)
    @campuse = campuse
    @semester = semester
    @grade_ids = Array(grade_ids).map(&:to_i)
  end

  def available?
    @campuse.present? && @semester.present? && @grade_ids.any?
  end

  def sections
    return @sections if defined?(@sections)

    @sections = if available?
      load_context
      {
        absence_makeup: build_absence_section,
        warning: build_warning_section,
        transfer: build_transfer_section,
        new_students: build_new_student_section
      }
    else
      {}
    end
  end

  private
    def load_context
      @eligible_student_ids = Student.active
        .where(campuse_id: @campuse.id, grade_id: @grade_ids)
        .pluck(:id)
      @visible_klasses = SemesterKlass
        .where(campuse_id: @campuse.id, semester_id: @semester.id, grade_id: @grade_ids)
        .includes(:grade, :subject)
      @klass_by_id = @visible_klasses.index_by(&:id)
      @visible_klass_ids = @klass_by_id.keys

      @current_in_class_enrollments = if @visible_klass_ids.any? && @eligible_student_ids.any?
        KlassStudent.active
          .where(semester_klass_id: @visible_klass_ids, student_id: @eligible_student_ids, status: "in")
          .includes(semester_klass: [ :grade, :subject ])
          .to_a
      else
        []
      end
      @in_class_student_ids = @current_in_class_enrollments.map(&:student_id).uniq
      @students_by_id = Student.where(id: @in_class_student_ids).includes(:grade).index_by(&:id)
      @enrollments_by_student = @current_in_class_enrollments.group_by(&:student_id)
    end

    def build_absence_section
      attendances = current_attendances_with_status(TRACKED_ABSENCE_STATUSES)
      source_course_ids = attendances
        .select { |attendance| ABSENCE_STATUSES.include?(attendance.status) }
        .map(&:course_id)
        .uniq
      makeups = if source_course_ids.any? && @in_class_student_ids.any?
        MakeupAttendance
          .where(student_id: @in_class_student_ids, source_course_id: source_course_ids)
          .includes(:course, semester_klass: [ :grade, :subject ])
          .to_a
      else
        []
      end
      makeups_by_key = makeups.group_by { |makeup| [ makeup.student_id, makeup.source_course_id ] }
      makeups_by_student = makeups.group_by(&:student_id)

      summaries = {}
      attendances.each do |attendance|
        student_id = attendance.klass_student.student_id
        summary = (summaries[student_id] ||= { missing: 0, makeup: 0, pending: 0, latest: nil, latest_key: nil })
        if ABSENCE_STATUSES.include?(attendance.status)
          summary[:missing] += 1
          if makeups_by_key.key?([ student_id, attendance.course_id ])
            summary[:makeup] += 1
          else
            summary[:pending] += 1
          end
        else
          summary[:makeup] += 1
        end

        latest_key = [ attendance.course.start_date || Date.new(1970, 1, 1), attendance.course.seq.to_i, attendance.id ]
        if summary[:latest_key].nil? || (latest_key <=> summary[:latest_key]).positive?
          summary[:latest] = attendance
          summary[:latest_key] = latest_key
        end
      end

      rows = summaries.filter_map do |student_id, summary|
        student = @students_by_id[student_id]
        next unless student

        latest = summary[:latest]
        labels = makeups_by_student.fetch(student_id, []).map do |makeup|
          "#{makeup.semester_klass.name} 第#{makeup.course.seq}课"
        end.uniq
        AbsenceRow.new(
          student: student,
          missing_count: summary[:missing],
          makeup_count: summary[:makeup],
          pending_count: summary[:pending],
          latest_attendance: latest,
          latest_course: latest&.course,
          latest_klass: latest ? @klass_by_id[latest.klass_student.semester_klass_id] : nil,
          cross_makeup_labels: labels
        )
      end
      rows.sort_by! do |row|
        [
          row.pending? ? 0 : 1,
          -row.pending_count,
          -(row.latest_course&.start_date&.to_time&.to_i || 0),
          row.student.name.to_s,
          row.student.id
        ]
      end

      count = rows.size
      pending_students = rows.count(&:pending?)
      Section.new(
        key: :absence_makeup,
        title: "缺课/补课学员概览",
        hint: "当前学期授权年级在班学员中，有缺课、事假、病假或已补课记录的学员；未补课优先展示。",
        count: count,
        rows: rows,
        stats: { pending_students: pending_students, completed_students: count - pending_students }
      )
    end

    def build_warning_section
      rows = []
      if @in_class_student_ids.any?
        latest_note_ids = CommunicationNote.home_school
          .where(campuse_id: @campuse.id, student_id: @in_class_student_ids)
          .recent
          .pluck(:student_id, :id)
          .each_with_object({}) { |(student_id, note_id), latest| latest[student_id] ||= note_id }
        notes_by_id = CommunicationNote.where(id: latest_note_ids.values).index_by(&:id)
        latest_note_ids.each do |student_id, note_id|
          note = notes_by_id[note_id]
          next unless note && CommunicationNote::WARNING_LIST_SCORE_RANGE.cover?(note.score.to_i)

          student = @students_by_id[student_id]
          next unless student

          rows << WarningRow.new(student: student, note: note)
        end
      end
      rows.sort_by! do |row|
        [ row.note.score.to_i, -row.note.happened_at.to_f, row.student.name.to_s, row.student.id ]
      end

      score_counts = CommunicationNote::WARNING_LIST_SCORE_RANGE.each_with_object({}) do |score, counts|
        counts[score] = rows.count { |row| row.note.score == score }
      end
      Section.new(
        key: :warning,
        title: "预警学员概览",
        hint: "当前学期在班学员中，最近一次家校沟通评价为 1–5 档的学员。",
        count: rows.size,
        rows: rows,
        stats: { score_counts: score_counts }
      )
    end

    def build_transfer_section
      rows = []
      transfer_enrollments = if @visible_klass_ids.any? && @eligible_student_ids.any?
        KlassStudent.active
          .where(semester_klass_id: @visible_klass_ids, student_id: @eligible_student_ids, status: "transfer")
          .includes(student: :grade, semester_klass: [ :grade, :subject ])
          .to_a
      else
        []
      end

      if transfer_enrollments.any?
        transfer_ks_ids = transfer_enrollments.map(&:id)
        transfer_source_ids = transfer_enrollments.map(&:student_id).uniq
        pointers = Attendance.joins(:course)
          .where(klass_student_id: transfer_ks_ids)
          .where.not(transfer_target_klass_id: nil)
          .includes(:course, transfer_target_klass: [ :grade, :subject ])
          .order(Arel.sql("courses.seq DESC, attendances.updated_at DESC, attendances.id DESC"))
          .to_a
          .each_with_object({}) { |attendance, map| map[attendance.klass_student_id] ||= attendance }
        fallback_targets = KlassStudent.active
          .where(transfer_source_klass_id: transfer_enrollments.map(&:semester_klass_id).uniq, student_id: transfer_source_ids)
          .order(id: :desc)
          .pluck(:student_id, :transfer_source_klass_id, :semester_klass_id)
          .each_with_object({}) do |(student_id, source_klass_id, target_klass_id), map|
            map[[ student_id, source_klass_id ]] ||= target_klass_id
          end

        moves_by_student = Hash.new { |hash, key| hash[key] = [] }
        students_by_id = {}
        transfer_enrollments.each do |enrollment|
          student = enrollment.student
          next unless student

          students_by_id[student.id] = student
          pointer = pointers[enrollment.id]
          target_klass = if pointer&.transfer_target_klass
            pointer.transfer_target_klass
          else
            target_klass_id = fallback_targets[[ student.id, enrollment.semester_klass_id ]]
            @klass_by_id[target_klass_id]
          end
          happened_on = if pointer
            pointer.course.start_date || pointer.updated_at&.to_date
          end
          moves_by_student[student.id] << TransferMove.new(
            source_klass: enrollment.semester_klass,
            target_klass: target_klass,
            happened_on: happened_on
          )
        end

        rows = moves_by_student.map do |student_id, moves|
          moves.sort_by! do |move|
            [ move.happened_on || Date.new(1970, 1, 1), move.source_klass.seq.to_i ]
          end.reverse!
          TransferRow.new(student: students_by_id.fetch(student_id), moves: moves)
        end
        rows.sort_by! do |row|
          [ -(row.latest_on&.to_time&.to_i || 0), row.student.name.to_s, row.student.id ]
        end
      end

      Section.new(
        key: :transfer,
        title: "换班（转出）学员概览",
        hint: "当前学期授权年级内已转出的学员，展示原班与转入班级；如有多次换班按最近时间排序。",
        count: rows.size,
        rows: rows,
        stats: {}
      )
    end

    def build_new_student_section
      pure_new_ids = GradeReport.new(
        campuse: @campuse, grade_ids: @grade_ids, semester_id: @semester.id, apply_exclusions: false
      ).category_student_ids[:new]
      target_ids = pure_new_ids & @in_class_student_ids

      rows = []
      if target_ids.any?
        lessons_by_student = Hash.new { |hash, key| hash[key] = [] }
        enrollments = @current_in_class_enrollments.select { |enrollment| target_ids.include?(enrollment.student_id) }
        if enrollments.any?
          Attendance.joins(:course, klass_student: :semester_klass)
            .where(klass_student_id: enrollments.map(&:id))
            .where.not(courses: { start_date: nil })
            .where.not(attendances: { status: "transfer_in" })
            .order(Arel.sql("courses.start_date ASC, courses.seq ASC, semester_klasses.id ASC, attendances.id ASC"))
            .pluck(
              "klass_students.student_id", "attendances.status", "courses.seq", "courses.start_date", "semester_klasses.id"
            ).each do |student_id, raw_status, seq, start_date, klass_id|
              lessons = lessons_by_student[student_id]
              next if lessons.size >= 3

              status = raw_status.is_a?(String) ? raw_status : Attendance.statuses.key(raw_status.to_i)
              lessons << LessonLog.new(seq: seq, status: status, start_date: start_date, klass: @klass_by_id[klass_id])
            end
        end

        target_ids.each do |student_id|
          student = @students_by_id[student_id]
          next unless student

          klass_names = @enrollments_by_student.fetch(student_id, []).map { |enrollment| enrollment.semester_klass.name }.uniq.sort
          rows << NewStudentRow.new(
            student: student,
            lessons: lessons_by_student.fetch(student_id, []),
            klass_names: klass_names
          )
        end
      end
      rows.sort_by! do |row|
        [ row.attention? ? 0 : 1, row.student.name.to_s, row.student.id ]
      end

      Section.new(
        key: :new_students,
        title: "纯新学员（前三次课）概览",
        hint: "当前学期授权年级在班、此前任何学期都没有入班记录的纯新学员；展示最早三次已开课考勤，前三次有缺勤优先。",
        count: rows.size,
        rows: rows,
        stats: { attention_count: rows.count(&:attention?) }
      )
    end

    def current_attendances_with_status(statuses)
      enrollment_ids = @current_in_class_enrollments.map(&:id)
      return [] if enrollment_ids.empty?

      Attendance
        .where(klass_student_id: enrollment_ids, status: statuses)
        .includes(:course, :klass_student)
        .to_a
    end
end
