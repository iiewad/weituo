# 阶段 5 P1：下学期续报意向的登记与「转预留」。
# 意向只允许指向当前学期的紧邻下学期；切学期后旧意向随历史只读。
class StudentIntentionService
  Result = Struct.new(:kind, :message, :intention, :reservation, keyword_init: true)

  INVALID_SEMESTER = "仅可为当前学期的下学期登记意向或预登记。"
  PRE_REGISTER_NOTICE = "该学员当前学期未入班，已登记为下学期预登记（不进入本学期名单与统计）。"
  ALREADY_ENROLLED = "该学员当前学期已入班，请通过下学期意向转预留。"

  class << self
    def current_window(campuse)
      current = Semester.effective_current(campuse.id)
      [ current, current&.related_next_semester ]
    end

    def upsert(student:, subject:, intention:, note:, actor:)
      unless StudentIntention::INTENTIONS.key?(intention.to_s)
        return Result.new(kind: :invalid_intention, message: "下学期意向只能是续报 / 待定 / 不续报。")
      end

      current, target = current_window(student.campuse)
      return Result.new(kind: :invalid_semester, message: INVALID_SEMESTER) if target.blank?

      record = StudentIntention.find_or_initialize_by(
        student_id: student.id, target_semester_id: target.id, subject_id: subject.id
      )
      record.assign_attributes(
        campuse_id: student.campuse_id, source_semester_id: current.id,
        intention: intention.to_s, note: note.to_s.strip.presence, updated_by: actor
      )
      return Result.new(kind: :invalid, message: record.errors.full_messages.join("；")) unless record.save

      Result.new(kind: :ok, intention: record)
    end

    def convert(intention, actor:)
      current, target = current_window(intention.campuse)
      if target.blank? || intention.target_semester_id != target.id
        return Result.new(kind: :invalid_semester, message: INVALID_SEMESTER)
      end
      unless intention.continue?
        return Result.new(kind: :not_continuing, message: "只有「续报」意向可转预留；不续报学员不进入下学期预留名单。")
      end

      existing = intention.reservation
      if existing
        return Result.new(kind: :skipped, intention: intention, reservation: existing,
          message: "已有同科目预留，已跳过。")
      end

      source_klass = current_subject_klass(intention, current)
      # belongs_to 校验时缓存过学员对象，转预留必须以库内最新年级为准（升年级批次走 update_all）
      student = intention.student.reload
      expected_grade = expected_target_grade(intention, source_klass)
      student_grade = student.grade
      if expected_grade && student_grade && student_grade.id != expected_grade.id
        return Result.new(kind: :grade_mismatch, intention: intention,
          message: "学员当前年级为 #{student_grade.name}，与目标年级 #{expected_grade.name} 不一致；" \
                   "如为留级学员，请先确认学员年级，或在目标年级班级页登记预留。")
      end

      grade = expected_grade || student_grade
      return Result.new(kind: :missing_grade, intention: intention, message: "请先为学员设置年级，再转预留。") if grade.blank?

      reservation = Reservation.create!(
        student: student, semester: target, subject: intention.subject,
        grade: grade, genre: source_klass&.genre || default_genre, teacher: nil,
        source_semester: current, source_semester_klass: source_klass
      )
      touch_converted(intention, actor)
      Result.new(kind: :created, intention: intention, reservation: reservation,
        message: "已生成下学期预留。")
    rescue ActiveRecord::RecordInvalid => e
      Result.new(kind: :invalid, intention: intention, message: "转预留失败：#{e.record.errors.full_messages.join("；")}")
    end

    # 阶段 5 P1：新学员预登记——仅限当前学期未入班学员直接建下学期预留（源班级为空）；
    # 已入班学员走「下学期意向 → 转预留」，后端直接拒绝。
    def pre_register(student:, subject:, genre:, actor:)
      current, target = current_window(student.campuse)
      return Result.new(kind: :invalid_semester, message: INVALID_SEMESTER) if target.blank?
      unless SemesterKlass::GENRE_MAP.value?(genre.to_s)
        return Result.new(kind: :invalid_genre, message: "请选择目标班型。")
      end

      if KlassStudent.active
        .where(student_id: student.id, status: "in")
        .joins(:semester_klass)
        .where(semester_klasses: { semester_id: current.id })
        .exists?
        return Result.new(kind: :already_enrolled, message: ALREADY_ENROLLED)
      end

      if Reservation.exists?(student_id: student.id, semester_id: target.id, subject_id: subject.id)
        return Result.new(kind: :skipped, message: "已有同科目预留，已跳过。")
      end

      student = student.reload
      grade = student.grade
      return Result.new(kind: :missing_grade, message: "请先为学员设置年级，再预登记。") if grade.blank?

      reservation = Reservation.create!(
        student: student, semester: target, subject: subject, grade: grade,
        genre: genre, teacher: nil, source_semester: current, source_semester_klass: nil
      )
      Result.new(kind: :created, reservation: reservation, message: PRE_REGISTER_NOTICE)
    rescue ActiveRecord::RecordInvalid => e
      Result.new(kind: :invalid, message: "预登记失败：#{e.record.errors.full_messages.join("；")}")
    end

    private
      # 当前学期该学员该科目的在班班级（转预留的来源）
      def current_subject_klass(intention, current)
        return nil if current.blank?

        KlassStudent.active
          .where(student_id: intention.student_id, status: "in")
          .joins(:semester_klass)
          .where(semester_klasses: { semester_id: current.id, subject_id: intention.subject_id })
          .order("semester_klasses.grade_id DESC, semester_klasses.id DESC")
          .first&.semester_klass
      end

      # 目标年级 = 来源班级年级 +1（有映射时）；无来源班级时取学员当前年级
      def expected_target_grade(intention, source_klass)
        return intention.student.grade if source_klass.blank?

        Grade.find_by(campuse_id: intention.campuse_id, level: source_klass.grade.level + 1) || source_klass.grade
      end

      def default_genre
        SemesterKlass::GENRE_MAP.values.first
      end

      def touch_converted(intention, actor)
        intention.touch
        intention.update_column(:updated_by_id, actor.id) if actor
      end
  end
end
