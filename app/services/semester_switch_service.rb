# 当前学期切换服务（阶段 2）：结学期检查（dry-run）+ 切换事务 + 超管回退。
# 口径：仅可切换到紧邻下学期；检查分阻断 / 需确认 / 仅提示三组；
# 切换事务内锁校区行、关旧学期当前考试指针、pending 预留不删不迁（切后在预留表「当前学期待处理」可见）。
class SemesterSwitchService
  Check = Struct.new(:key, :level, :label, :detail, :href, keyword_init: true)
  Summary = Struct.new(:old, :target, :closed_exam_pointers, :carryover_pending, keyword_init: true)

  class Result
    attr_reader :old, :target, :checks, :readonly_counts

    def initialize(old:, target:, checks:, readonly_counts: {})
      @old = old
      @target = target
      @checks = checks
      @readonly_counts = readonly_counts
    end

    def blockers = checks.select { |check| check.level == :block }
    def confirmations = checks.select { |check| check.level == :confirm }
    def notices = checks.select { |check| check.level == :notice }

    def blocked? = blockers.any?
    def ok? = blockers.empty? && confirmations.empty?
    def missing_confirmations(acknowledged) = confirmations.map(&:key) - Array(acknowledged).map(&:to_s)
  end

  class << self
    def check(campuse, target, acknowledged: [])
      invalid = target_invalid_result(campuse, target)
      return invalid if invalid

      old = Semester.effective_current(campuse.id)
      checks = []
      checks.concat(target_readiness_checks(target))
      checks.concat(closing_checks(old))
      checks.concat(preparation_checks(old, target))
      checks.concat(notice_checks(old, target))
      result = Result.new(old:, target:, checks:, readonly_counts: readonly_counts(old))
      return result if result.blocked?

      missing = result.missing_confirmations(acknowledged)
      unless missing.empty?
        result.checks << Check.new(key: "missing_ack", level: :block,
          label: "还有 #{missing.size} 项警告未确认", detail: missing.join("、"))
      end
      result
    end

    # 切换事务：调用方确认 report 无阻断后执行；并发下以校区行锁 + 紧邻校验兜底。
    def switch!(campuse:, target:, actor:, report: nil)
      report ||= check(campuse, target)
      return [ :blocked, report ] if report.blocked?

      outcome = nil
      ActiveRecord::Base.transaction do
        campuse.with_lock do
          current = Semester.effective_current(campuse.id)
          if current.blank? || target.blank? || target.id != current.related_next_semester&.id
            outcome = [ :blocked, check(campuse, target) ]
            next
          end

          closed = ExamGradeCurrent.joins(:exam).where(exams: { semester_id: current.id })
          closed_count = closed.count
          closed.destroy_all
          target.update!(current: true)

          carryover = Reservation.pending.where(semester_id: target.id).count
          SemesterAuditLog.create!(
            campuse:, actor:, event: "switch", from_semester: current, to_semester: target,
            details: { readonly: readonly_counts(current), closed_exam_pointers: closed_count, carryover_pending: carryover }
          )
          outcome = [ :ok, Summary.new(old: current, target:, closed_exam_pointers: closed_count, carryover_pending: carryover) ]
        end
      end
      outcome
    end

    # 超管回退：仅退一步（上一学期重新成为当前），业务数据不删除；有数据必须显式确认。
    def rollback_check(campuse)
      current = Semester.effective_current(campuse.id)
      previous = current&.related_previous_semester
      return { previous: nil, data_counts: {} } if previous.nil? || current.nil?

      { previous:, current:, data_counts: readonly_counts(current) }
    end

    def rollback!(campuse:, actor:, reason:)
      current = Semester.effective_current(campuse.id)
      previous = current&.related_previous_semester
      return [ :invalid, nil ] if previous.nil? || current.nil?

      counts = readonly_counts(current)
      closed = 0
      ActiveRecord::Base.transaction do
        campuse.with_lock do
          pointers = ExamGradeCurrent.joins(:exam).where(exams: { semester_id: current.id })
          closed = pointers.count
          pointers.destroy_all
          previous.update!(current: true)

          SemesterAuditLog.create!(
            campuse:, actor:, event: "rollback", from_semester: current, to_semester: previous,
            reason:, details: { leftover_data: counts, closed_exam_pointers: closed }
          )
        end
      end
      [ :ok, Summary.new(old: current, target: previous, closed_exam_pointers: closed, carryover_pending: 0) ]
    end

    private
      def target_invalid_result(campuse, target)
        current = Semester.effective_current(campuse.id)
        if current.nil?
          return invalid_report(target, "该校区还没有当前学期，请先在学期管理创建学期。")
        end
        return invalid_report(target, "请选择要设为当前的学期。") if target.blank? || target.campuse_id != campuse.id

        return Result.new(old: current, target: current,
          checks: [ Check.new(key: "already_current", level: :block, label: "「#{current.name}」已经是当前学期") ]) if target.id == current.id

        next_semester = current.related_next_semester
        if next_semester.nil?
          return invalid_report(target, "当前学期「#{current.name}」之后还没有学期，请先到「学期准备」创建下学期。")
        end
        if target.seq < current.seq
          return invalid_report(target, "「#{target.name}」是历史学期，已锁定，不能作为当前学期。")
        end
        if target.id != next_semester.id
          return invalid_report(target, "只能切换到紧邻的下学期「#{next_semester.name}」；目标学期无效：只能选择当前学期或紧邻的下学期。")
        end
        nil
      end

      def invalid_report(target, message)
        Result.new(old: nil, target:,
          checks: [ Check.new(key: "target_invalid", level: :block, label: message) ])
      end

      # 阻断项：目标学期无法开课
      def target_readiness_checks(target)
        checks = []
        unless GradeSubject.where(semester_id: target.id).exists?
          checks << Check.new(key: "no_grade_subjects", level: :block,
            label: "目标学期还没有配置年级科目，切换后无法排课与开班",
            detail: "请先在「年级科目管理」为该学期配置组合与课次",
            href: Rails.application.routes.url_helpers.admin_grade_subjects_path(semester_id: target.id))
        end
        checks
      end

      # 旧学期收尾警告：未开课 / 考勤未录 / 成绩未录 / pending 排除 / 旧学期 pending 预留（将被归档）
      def closing_checks(old)
        checks = []
        klass_ids = SemesterKlass.where(semester_id: old.id).select(:id)
        course_ids = Course.where(semester_klass_id: klass_ids).select(:id)

        unstarted_count = Course.where(id: course_ids).where(start_date: nil).count
        unstarted_klasses = SemesterKlass.joins(:courses)
          .where(courses: { start_date: nil }).distinct.count if unstarted_count.positive?
        if unstarted_count.positive?
          checks << Check.new(key: "unstarted_courses", level: :confirm,
            label: "旧学期还有 #{unstarted_count} 个未开课课次", detail: "涉及 #{unstarted_klasses} 个班级，切换后不能再开课")
        end

        # 开课时默认写 normal；教师点过名会带 marked_by，剩余即「未核对」
        unmarked = Attendance.where(course_id: course_ids, status: "normal", marked_by_id: nil).count
        if unmarked.positive?
          checks << Check.new(key: "unmarked_attendance", level: :confirm,
            label: "旧学期 #{unmarked} 条考勤仍是未点名的「正常」", detail: "默认值无法区分漏录，切换后考勤锁定，请先核对")
        end

        exams = Exam.where(semester_id: old.id)
        exams.each do |exam|
          missing = exam.cohort.count - exam.exam_records.count
          next unless missing.positive?

          checks << Check.new(key: "unrecorded_scores_#{exam.id}", level: :confirm,
            label: "「#{exam.name}」还有 #{missing} 人未录成绩",
            detail: "切换后成绩只读，需超管解锁才能补录",
            href: Rails.application.routes.url_helpers.admin_exam_scores_path(exam))
        end

        pending_exclusions = StudentExclusion.where(semester_id: old.id, status: "pending").count
        if pending_exclusions.positive?
          checks << Check.new(key: "pending_exclusions", level: :confirm,
            label: "旧学期还有 #{pending_exclusions} 条待审批排除", detail: "切换后冻结，不再能审批或撤销")
        end
        checks
      end

      # 目标学期（新学期）准备度
      def preparation_checks(old, target)
        checks = []
        carryover = Reservation.pending.where(semester_id: target.id).count
        if carryover.positive?
          checks << Check.new(key: "carryover_reservations", level: :confirm,
            label: "下学期还有 #{carryover} 条待分班预留",
            detail: "切换后进入预留表「当前学期待处理」，请尽快生成班级或入班",
            href: Rails.application.routes.url_helpers.admin_reservations_path)
        end

        entries = SemesterCalendarEntry.where(semester_id: target.id)
        if entries.empty?
          checks << Check.new(key: "calendar_empty", level: :confirm,
            label: "目标学期校历为空", detail: "切换后无法按校历排课，请在「校历」录入上课日期",
            href: Rails.application.routes.url_helpers.admin_semester_calendar_path(semester_id: target.id))
        elsif target.weekend? && !%w[saturday sunday].any? { |day| entries.where(day_type: day).exists? }
          checks << Check.new(key: "calendar_incomplete", level: :confirm,
            label: "目标学期校历缺少周六 / 周日日期", detail: "请补全后再切换",
            href: Rails.application.routes.url_helpers.admin_semester_calendar_path(semester_id: target.id))
        elsif target.daily? && !%w[phase1 phase2].all? { |day| entries.where(day_type: day).exists? }
          checks << Check.new(key: "calendar_incomplete", level: :confirm,
            label: "目标学期校历一期 / 二期日期不完整", detail: "请补全后再切换",
            href: Rails.application.routes.url_helpers.admin_semester_calendar_path(semester_id: target.id))
        end

        klasses = SemesterKlass.where(semester_id: target.id)
        no_teacher = klasses.where(teacher_id: nil).count
        no_room = klasses.where(classroom_id: nil).count
        no_slot = klasses.where(time_slot_id: nil).count
        missing = [ ("#{no_teacher} 个班缺教师" if no_teacher.positive?),
                    ("#{no_room} 个班缺教室" if no_room.positive?),
                    ("#{no_slot} 个班缺时段" if no_slot.positive?) ].compact
        if missing.any?
          checks << Check.new(key: "missing_resources", level: :confirm,
            label: "新学期 #{missing.join("、")}", detail: "开课相关配置不完整，可切换后再补齐")
        end

        archived = klasses.joins(:teacher).merge(Teacher.archived).distinct.count
        if archived.positive?
          checks << Check.new(key: "archived_teachers", level: :confirm,
            label: "新学期 #{archived} 个班的教师已归档", detail: "请更换教师或恢复账号")
        end

        mismatch = KlassStudent.active.joins(:semester_klass, :student)
          .where(semester_klasses: { semester_id: target.id }, status: "in")
          .where("students.grade_id <> semester_klasses.grade_id").count
        # 阶段 5：年度升年级批次未执行时强警告（不阻断），附「去执行升年级」入口
        pending_gap = Reservation.pending.where(semester_id: target.id)
          .joins(:student).where("students.grade_id <> reservations.grade_id").count
        if (mismatch + pending_gap).positive? && !GradePromotion.executed_for?(target.campuse)
          checks << Check.new(key: "promotion_not_run", level: :confirm,
            label: "本学年升年级批次尚未执行",
            detail: "还有学员尚未完成本学年升年级，下学期高年级班级与预留将无法入班，请先执行升年级。",
            href: Rails.application.routes.url_helpers.admin_grade_promotion_path)
        end
        if mismatch.positive?
          checks << Check.new(key: "grade_mismatch", level: :confirm,
            label: "新学期 #{mismatch} 名在班学员年级与班级不符", detail: "升年级后请核对名单")
        end
        checks
      end

      # 仅提示：自动处理项与状态说明
      def notice_checks(old, target)
        checks = []
        pointers = ExamGradeCurrent.joins(:exam).where(exams: { semester_id: old.id })
        if pointers.exists?
          names = pointers.map { |pointer| pointer.exam.name }.uniq.join("、")
          checks << Check.new(key: "close_exam_pointers", level: :notice,
            label: "切换时自动关闭旧学期的当前考试：#{names}", detail: "新学期请在「成绩管理」重新设置当前考试")
        end

        target_pointers = ExamGradeCurrent.joins(:exam).where(exams: { semester_id: target.id })
        if target_pointers.exists?
          names = target_pointers.map { |pointer| pointer.exam.name }.uniq.join("、")
          checks << Check.new(key: "target_exam_active", level: :notice,
            label: "目标学期已有考试设为当前考试：#{names}", detail: "系统不会自动调整，可在成绩管理中确认")
        end

        stranded = Reservation.pending.where(semester_id: old.id).count
        in_klass_ids = KlassStudent.active.where(status: "in").where(semester_klass_id: SemesterKlass.where(semester_id: target.id).select(:id))
          .select(:semester_klass_id).distinct
        empty_count = SemesterKlass.where(semester_id: target.id).where.not(id: in_klass_ids).count
        if empty_count.positive?
          checks << Check.new(key: "empty_rosters", level: :notice,
            label: "新学期 #{empty_count} 个班还没有在班学员", detail: "空班可继续复制或预留建班")
        end

        unowned = SemesterKlass.where(semester_id: target.id, grade_director_id: nil).count
        if unowned.positive?
          checks << Check.new(key: "unowned_classes", level: :notice,
            label: "新学期 #{unowned} 个班未指定班级归属", detail: "可在用户管理「同步班级」或批量编辑归属补齐")
        end

        not_promoted = Reservation.pending.where(semester_id: target.id)
          .joins(:student).where("students.grade_id <> reservations.grade_id").count
        if not_promoted.positive?
          checks << Check.new(key: "not_promoted", level: :notice,
            label: "#{not_promoted} 条待分班预留按旧年级登记", detail: "请在「升年级」页执行本学年批次后核对学员年级；个别调整编辑学员年级")
        end
        if stranded.positive?
          checks << Check.new(key: "old_pending_reservations", level: :notice,
            label: "旧学期还有 #{stranded} 条未处理预留", detail: "切换后随旧学期归档，只读保留；确需处理请联系管理员安排更正")
        end
        checks
      end

      def readonly_counts(semester)
        klass_ids = SemesterKlass.where(semester_id: semester.id).select(:id)
        course_ids = Course.where(semester_klass_id: klass_ids).select(:id)
        {
          klasses: SemesterKlass.where(semester_id: semester.id).count,
          started_courses: Course.where(id: course_ids).where.not(start_date: nil).count,
          attendances: Attendance.where(course_id: course_ids).count,
          exams: Exam.where(semester_id: semester.id).count,
          records: ExamRecord.joins(:exam).where(exams: { semester_id: semester.id }).count,
          pending_reservations: Reservation.pending.where(semester_id: semester.id).count,
          exclusions: StudentExclusion.where(semester_id: semester.id).count,
          notes: CommunicationNote.where(semester_id: semester.id).count
        }
      end
  end
end
