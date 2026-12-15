module SemesterScheduling
  # 学期交替排课：把未达标来源班的待分班预留安置到「新建班」或「复制来的班」。
  # 同时抽出原预留表 batch_enroll 复用的 klass_settings_for / create_klass_for / enroll；
  # 现有 batch_enroll 的外部行为、文案与测试保持不变。
  class PlacementService
    class BlockedError < StandardError; end
    class UnauthorizedGenre < StandardError; end

    Plan = Struct.new(
      :groups, :rejected_reservations, :rejected_groups, :hard_errors, :class_conflicts,
      :override_accepted, :selected_reservation_ids, keyword_init: true
    ) do
      def blocking?
        hard_errors.any? || (class_conflicts.any? && !override_accepted?) || groups.empty?
      end

      def blocking_reasons
        reasons = hard_errors.dup
        if class_conflicts.any? && !override_accepted?
          reasons << "存在 #{class_conflicts.size} 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再执行"
        end
        reasons << "没有可安置的待分班预留" if groups.empty? && reasons.empty?
        reasons.uniq
      end

      def override_accepted?
        truthy = override_accepted
        truthy == true || truthy.to_s.in?(%w[1 true on yes])
      end
    end

    Result = Struct.new(
      :targets, :source_klass_ids, :reservation_ids, :placed_count, :grade_skipped_count,
      :conflict_labels, :same_subject_names, :failed_count, :override_conflicts,
      keyword_init: true
    ) do
      def conflict_count
        conflict_labels.size
      end

      def same_subject_count
        same_subject_names.size
      end
    end

    class << self
      def configured_times(semester, grade, subject, campuse: nil)
        campuse ||= Current.campuse
        campuse.grade_subjects.find_by(
          semester_id: semester.id, grade_id: grade.id, subject_id: subject.id
        )&.times || 16
      end

      # 读取弹窗里该分组自定义的班级信息，缺省时回退到预留本身的取值（现有 batch_enroll 行为）
      def klass_settings_for(sample, settings: {}, campuse: nil)
        campuse ||= Current.campuse
        settings = {} if settings.blank?
        grade = campuse.grades.find_by(id: settings[:grade_id]) || sample.grade
        genre = settings[:genre].presence_in(SemesterKlass::GENRE_MAP.values) || sample.genre
        phase = settings[:phase].to_i
        phase = sample.phase unless SemesterKlass::PHASE_PREFIX.key?(phase)
        times = settings[:times].to_i
        times = configured_times(sample.semester, grade, sample.subject, campuse: campuse) if times <= 0
        teacher = campuse.teachers.active.find_by(id: settings[:teacher_id], subject_id: sample.subject_id)
        teacher ||= sample.teacher unless sample.teacher&.archived?
        teacher = nil if teacher && !teacher.covers?(grade.id, genre)

        { grade: grade, genre: genre, phase: phase, times: times, teacher: teacher }
      end

      def create_klass_for(campuse:, user:, semester:, grade:, subject:, genre:, phase:, teacher:,
                           times: nil, classroom: nil, time_slot: nil, day_type: nil,
                           source_semester_klass: nil, access: nil, seq: nil)
        if access && !access.klass_genre_allowed?(genre)
          raise UnauthorizedGenre, "无权操作该班型的班级"
        end

        times ||= configured_times(semester, grade, subject, campuse: campuse)
        seq ||= SemesterKlass.next_seq(
          campuse_id: campuse.id, semester_id: semester.id,
          grade_id: grade.id, subject_id: subject.id, genre: genre, phase: phase
        )
        SemesterKlass.create!(
          semester: semester, campuse: campuse, grade: grade, subject: subject,
          teacher: teacher, genre: genre, phase: phase, created_by: user,
          grade_director: GradeDirectorClassOwnership.owner_for(campuse.id, grade.id, genre),
          seq: seq, times: times, classroom: classroom, time_slot: time_slot,
          day_type: day_type, source_semester_klass: source_semester_klass
        )
      end

      # 学员年级与班级年级一致才可进班：未升级跳过并保持待分班；同学期已在同科目其他班仍加入并提醒；
      # 与同学期其他班时段冲突的不加入保持待分班。
      # 返回 [已加入, 年级不符跳过, 同科目重复加入, 时段冲突未加入, 未能加入]
      def enroll(klass, reservations)
        enrolled = 0
        grade_skipped = 0
        subject_conflicts = []
        conflict_labels = []
        failed = 0
        reservations.each do |reservation|
          if reservation.student.grade_id != klass.grade_id
            grade_skipped += 1
            next
          end

          student = reservation.student
          conflict_names = ScheduleConflict.conflicting_klass_names(student, klass)
          if conflict_names.any?
            conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）"
            next
          end

          conflict = student.enrolled_in_same_subject?(klass)
          unless student.join_klass(klass, course_seq: 1)
            failed += 1
            next
          end

          subject_conflicts << student.identity_label if conflict
          reservation.update!(semester_klass_id: klass.id, teacher: klass.teacher)
          enrolled += 1
        end
        [ enrolled, grade_skipped, subject_conflicts, conflict_labels, failed ]
      end

      def group_label(reservation)
        base = "#{reservation.grade.name} · #{reservation.subject.name} · " \
          "#{SemesterKlass::GENRE_MAP_REVERSE[reservation.genre]} #{SemesterKlass::PHASE_PREFIX[reservation.phase]}"
        reservation.teacher ? "#{base} · #{reservation.teacher.name}老师" : base
      end
    end

    def initialize(campuse:, user:, access:, target_semester:, source_semester:)
      @campuse = campuse
      @user = user
      @access = access
      @target_semester = target_semester
      @source_semester = source_semester
    end

    # 复制来的班：目标学期（下一学期）+ source_semester_klass_id 非空 + 同校区 + visible_klasses
    def available_copied_klasses
      @available_copied_klasses ||= begin
        scope = @access.visible_klasses(
          SemesterKlass.where(semester_id: @target_semester.id, campuse_id: @campuse.id)
            .where.not(source_semester_klass_id: nil)
        )
        scope.includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot, :campuse)
          .to_a.sort_by { |klass| [ klass.grade.level, klass.subject_id, *klass.display_order_key, klass.id ] }
      end
    end

    # 可供当前用户选择的复制班：在可见复制班基础上再按班型授权过滤
    def selectable_copied_klasses
      available_copied_klasses.select { |klass| @access.klass_genre_allowed?(klass.genre) }
    end

    def pending_reservations_for(source_klasses)
      source_ids = Array(source_klasses).map(&:id)
      return Reservation.none if source_ids.empty?

      @access.visible_reservations
        .where(semester_id: @target_semester.id, source_semester_klass_id: source_ids)
        .pending
        .includes(:grade, :subject, :teacher, :source_semester_klass, :semester_klass, student: :grade)
    end

    # 分组建议：优先同年级+同科目的复制班（同班型 > 同阶段 > 同教师），否则新建班沿用来源班配置
    def suggestion_for(group, copied_klasses = available_copied_klasses)
      sample = group.first
      copied = copied_klasses
        .select { |klass| klass.grade_id == sample.grade_id && klass.subject_id == sample.subject_id }
        .min_by do |klass|
          [
            klass.genre == sample.genre ? 0 : 1,
            klass.phase == sample.phase ? 0 : 1,
            klass.teacher_id == sample.teacher_id ? 0 : 1,
            *klass.display_order_key,
            klass.id
          ]
        end
      if copied
        {
          target_type: "copied", copied_klass: copied,
          label: "并入复制来的班级 #{copied.name}（#{SemesterKlass::GENRE_MAP_REVERSE[copied.genre]} #{SemesterKlass::PHASE_PREFIX[copied.phase]}）"
        }
      else
        source_klass = sample.source_semester_klass
        grade = sample.grade
        genre = source_klass&.genre.presence_in(SemesterKlass::GENRE_MAP.values) || sample.genre
        phase = source_klass&.phase
        phase = sample.phase unless SemesterKlass::PHASE_PREFIX.key?(phase)
        times = source_klass&.times || self.class.configured_times(sample.semester, grade, sample.subject, campuse: @campuse)
        teacher = sample.teacher
        teacher = nil if teacher && (teacher.archived? || !teacher.covers?(grade.id, genre) || teacher.subject_id != sample.subject_id)
        {
          target_type: "new", copied_klass: nil,
          label: "新建班级（#{SemesterKlass::GENRE_MAP_REVERSE[genre] || genre} #{SemesterKlass::PHASE_PREFIX[phase] || phase}）",
          new_settings: {
            grade_id: grade.id, genre: genre, phase: phase, times: times,
            teacher_id: teacher&.id, classroom_id: nil, time_slot_id: nil, day_type: nil
          }
        }
      end
    end

    # 构建预览计划：按分组选择目标并模拟入班；不写库
    def build_plan(reservation_ids:, groups: {}, override_conflicts: false)
      normalized_ids = Array(reservation_ids).map(&:to_i).reject(&:zero?).uniq.sort
      normalized_groups = normalize_groups(groups)

      plan = Plan.new(
        groups: [], rejected_reservations: [], rejected_groups: [], hard_errors: [],
        class_conflicts: [], override_accepted: truthy?(override_conflicts),
        selected_reservation_ids: normalized_ids
      )
      if normalized_ids.empty?
        plan.hard_errors << "请先选择待分班的预留学员"
        return plan
      end

      base_scope = Reservation.joins(:student).where(
        semester_id: @target_semester.id,
        source_semester_klass_id: source_klass_ids_in_scope,
        students: { campuse_id: @campuse.id }
      )
      base = base_scope.where(id: normalized_ids).includes(
        :student, :teacher, :source_semester_klass, :semester, :grade, :subject, semester_klass: [ :grade, :subject ]
      ).order(:id).to_a
      if base.size != normalized_ids.size
        raise ActiveRecord::RecordNotFound, "Reservation not found"
      end

      visible_ids = @access.visible_reservations.where(id: normalized_ids).pluck(:id).to_set
      pending = []
      base.each do |reservation|
        unless visible_ids.include?(reservation.id)
          plan.rejected_reservations << { reservation: nil, reservation_id: reservation.id, reason: "无权限安置该预留学员", hard: true }
          plan.hard_errors << "预留 ##{reservation.id} 无权限安置"
          next
        end
        if reservation.generated?
          owner_name = reservation.semester_klass&.name || "班级 ##{reservation.semester_klass_id}"
          plan.rejected_reservations << {
            reservation: reservation, reason: "该预留已分班（当前归属：#{owner_name}），不参与安置", hard: false
          }
          next
        end
        pending << reservation
      end

      if plan.hard_errors.any?
        plan.hard_errors.uniq!
        return plan
      end

      prepare_conflict_context
      copied_klasses = selectable_copied_klasses
      copied_first_course_ids = Course.where(
        semester_klass_id: copied_klasses.map(&:id), seq: 1
      ).pluck(:semester_klass_id).to_set
      virtual_enrollments = Hash.new { |hash, key| hash[key] = [] }
      planned_new = []

      pending.group_by(&:group_key_string).each do |key, group|
        group = group.sort_by(&:id)
        raw = normalized_groups[key] || {}
        suggestion = suggestion_for(group, copied_klasses)
        build_group(
          plan, key, group, raw, suggestion, copied_first_course_ids,
          virtual_enrollments, planned_new
        )
      end

      plan.class_conflicts = plan.groups.flat_map { |group| group[:conflicts] }.uniq
      plan
    end

    # 整批一个事务：学员年级不符 / 冲突跳过并保持 pending 不回滚；班级级校验 / 异常整批回滚
    def execute(plan)
      raise BlockedError, plan.blocking_reasons.join("；") if plan.blocking?

      result = Result.new(
        targets: [], source_klass_ids: plan.groups.flat_map { |group| group[:reservations].map(&:source_semester_klass_id) }.uniq,
        reservation_ids: plan.groups.flat_map { |group| group[:reservations].map(&:id) }.sort,
        placed_count: 0, grade_skipped_count: 0, conflict_labels: [], same_subject_names: [],
        failed_count: 0,
        override_conflicts: plan.override_accepted? ? plan.class_conflicts.map(&:as_json) : []
      )

      ActiveRecord::Base.transaction do
        plan.groups.each do |group|
          if group[:target_type] == :copied
            klass = group[:copied_klass]
            outcome = enroll_group(klass, group[:reservations])
            accumulate_result(result, klass, group, outcome, type: :copied)
          else
            matching = group[:reservations].any? { |reservation| reservation.student.grade_id == group[:grade].id }
            unless matching
              result.grade_skipped_count += group[:reservations].size
              next
            end

            klass = self.class.create_klass_for(
              campuse: @campuse, user: @user, semester: @target_semester,
              grade: group[:grade], subject: group[:subject], genre: group[:genre],
              phase: group[:phase], teacher: group[:teacher], times: group[:times],
              classroom: group[:classroom], time_slot: group[:time_slot], day_type: group[:day_type],
              source_semester_klass: nil, access: @access, seq: group[:preview_seq]
            )
            outcome = enroll_group(klass, group[:reservations])
            accumulate_result(result, klass, group, outcome, type: :new)
          end
        end
      end

      result
    end

    private
      def enroll_group(klass, reservations)
        self.class.enroll(klass, reservations)
      end

      def accumulate_result(result, klass, group, outcome, type:)
        enrolled, grade_skipped, subject_conflicts, conflict_labels, failed = outcome
        result.placed_count += enrolled
        result.grade_skipped_count += grade_skipped
        result.same_subject_names.concat(subject_conflicts)
        result.conflict_labels.concat(conflict_labels)
        result.failed_count += failed
        result.targets << {
          type: type.to_s, klass_id: klass.id, klass_name: klass.name,
          reservation_ids: group[:reservations].map(&:id),
          enrolled: enrolled, grade_skipped: grade_skipped,
          conflict_count: conflict_labels.size, same_subject_count: subject_conflicts.size,
          failed: failed
        }
      end

      def source_klass_ids_in_scope
        @source_klass_ids_in_scope ||= SemesterKlass.where(
          campuse_id: @campuse.id, semester_id: @source_semester.id
        ).pluck(:id)
      end

      def prepare_conflict_context
        @target_klasses_for_conflict = SemesterKlass.where(
          semester_id: @target_semester.id, campuse_id: @campuse.id
        ).includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot, :campuse).to_a
        @used_seqs = Hash.new { |hash, key| hash[key] = {} }
        @target_klasses_for_conflict.each do |klass|
          key = [ klass.grade_id, klass.subject_id, klass.genre, klass.phase ]
          @used_seqs[key][klass.seq] = true
        end
        @classrooms_by_id = @campuse.classrooms.index_by(&:id)
        @time_slots_by_id = @campuse.time_slots.index_by(&:id)
        @grades_by_id = @campuse.grades.index_by(&:id)
        @teachers_by_id = @campuse.teachers.active.includes(:subject).index_by(&:id)
        @next_virtual_klass_id = -1
      end

      def build_group(plan, key, group, raw, suggestion, copied_first_course_ids, virtual_enrollments, planned_new)
        sample = group.first
        label = self.class.group_label(sample)
        target_type = raw[:target_type].presence || suggestion[:target_type]

        if target_type == "copied"
          build_copied_group(
            plan, key, group, raw, suggestion, label, copied_first_course_ids, virtual_enrollments
          )
        else
          build_new_group(plan, key, group, raw, suggestion, label, virtual_enrollments, planned_new)
        end
      end

      def build_copied_group(plan, key, group, raw, suggestion, label, copied_first_course_ids, virtual_enrollments)
        sample = group.first
        klass_id = raw[:klass_id].presence || suggestion[:copied_klass]&.id
        klass = klass_id ? available_copied_klasses.find { |candidate| candidate.id == klass_id.to_i } : nil
        if klass.blank? || klass.grade_id != sample.grade_id || klass.subject_id != sample.subject_id
          reason = "所选目标班不符合条件（须为目标学期复制来的同年级同科目班级）"
          plan.rejected_groups << { key: key, label: label, reason: reason, hard: true }
          plan.hard_errors << "分组「#{label}」#{reason}"
          return
        end
        unless @access.klass_genre_allowed?(klass.genre)
          reason = "无权操作该班型的班级"
          plan.rejected_groups << { key: key, label: label, reason: reason, hard: true }
          plan.hard_errors << "分组「#{label}」#{reason}"
          return
        end

        preview = simulate_group_enroll(
          klass, group, virtual_enrollments, has_first_course: copied_first_course_ids.include?(klass.id),
          record_same_subject: true
        )
        plan.groups << {
          key: key, label: label, sample: sample, reservations: group, target_type: :copied,
          copied_klass: klass, teacher: klass.teacher, grade: klass.grade, subject: klass.subject,
          genre: klass.genre, phase: klass.phase, times: klass.times,
          classroom: klass.classroom, time_slot: klass.time_slot, day_type: klass.day_type,
          conflicts: [], skip_new_class: false, **preview
        }
      end

      def build_new_group(plan, key, group, raw, suggestion, label, virtual_enrollments, planned_new)
        sample = group.first
        defaults = suggestion[:new_settings] || {}
        errors = []

        grade = resolve_new_grade(raw, defaults, errors)
        genre = resolve_new_genre(raw, defaults, errors)
        phase = resolve_new_phase(raw, defaults, errors)
        times = resolve_new_times(raw, defaults, errors)
        teacher = resolve_new_teacher(raw, defaults, sample, grade, genre, errors)
        classroom = resolve_new_classroom(raw, errors)
        time_slot = resolve_new_time_slot(raw, errors)
        day_type = resolve_new_day_type(raw, errors)

        if errors.any?
          reject_group(plan, key, label, errors.join("；"))
          return
        end
        if teacher.blank?
          reject_group(plan, key, label, "未选择本科目的在任教师，无法生成班级")
          return
        end

        seq_key = [ grade.id, sample.subject_id, genre, phase ]
        seq_value = next_free_seq(seq_key)
        candidate = SemesterKlass.new(
          semester: @target_semester, campuse: @campuse, grade: grade, subject: sample.subject,
          teacher: teacher, genre: genre, phase: phase, times: times, seq: seq_value,
          classroom: classroom, time_slot: time_slot, day_type: day_type,
          created_by: @user,
          grade_director: GradeDirectorClassOwnership.owner_for(@campuse.id, grade.id, genre)
        )
        # 同一批多个新建候选必须拥有互不相同的临时 id，否则 ConflictChecker 会把同批候选误判为自身而跳过互检
        candidate.id = @next_virtual_klass_id
        @next_virtual_klass_id -= 1
        unless candidate.valid?
          reject_group(plan, key, label, candidate.errors.full_messages.join("；"))
          return
        end

        conflicts = ConflictChecker.klass_conflicts(
          candidate, against: @target_klasses_for_conflict + planned_new
        )
        matches_grade = group.any? { |reservation| reservation.student.grade_id == grade.id }
        skip_new_class = !matches_grade

        if skip_new_class
          preview = {
            preview_enrolled: 0, preview_grade_skipped: group.size,
            preview_skipped: group.map do |reservation|
              { reservation: reservation, reason: "尚未升级到目标年级（#{grade.name}）" }
            end,
            preview_conflicts: [], preview_same_subject: [], preview_failed: 0
          }
        else
          @used_seqs[seq_key][seq_value] = true
          planned_new << candidate
          preview = simulate_group_enroll(candidate, group, virtual_enrollments, has_first_course: true, record_same_subject: true)
        end

        plan.groups << {
          key: key, label: label, sample: sample, reservations: group, target_type: :new,
          copied_klass: nil, proposed_klass: candidate, preview_seq: seq_value,
          teacher: teacher, grade: grade, subject: sample.subject, genre: genre, phase: phase,
          times: times, classroom: classroom, time_slot: time_slot, day_type: day_type,
          conflicts: conflicts, skip_new_class: skip_new_class, **preview
        }
      end

      def reject_group(plan, key, label, reason)
        plan.rejected_groups << { key: key, label: label, reason: reason, hard: true }
        plan.hard_errors << "分组「#{label}」#{reason}"
      end

      def simulate_group_enroll(klass, reservations, virtual_enrollments, has_first_course:, record_same_subject:)
        enrolled = 0
        grade_skipped = 0
        conflict_labels = []
        same_subject_names = []
        failed = 0
        skipped = []

        reservations.each do |reservation|
          student = reservation.student
          if student.grade_id != klass.grade_id
            grade_skipped += 1
            skipped << { reservation: reservation, reason: "年级不符（当前 #{student.grade&.name || "未知"} 年级）" }
            next
          end

          conflict_names = ScheduleConflict.conflicting_klass_names(student, klass) +
            virtual_conflict_names(student.id, klass, virtual_enrollments)
          if conflict_names.any?
            label = "#{student.identity_label}（#{conflict_names.join("、")}）"
            conflict_labels << label
            skipped << { reservation: reservation, reason: "时段冲突：#{conflict_names.join("、")}" }
            next
          end
          unless has_first_course
            failed += 1
            skipped << { reservation: reservation, reason: "班级缺少第 1 课次，未能加入" }
            next
          end
          unless student.campuse_id == klass.campuse_id
            failed += 1
            skipped << { reservation: reservation, reason: "学员不属于当前校区，未能加入" }
            next
          end

          if record_same_subject
            same_subject = student.enrolled_in_same_subject?(klass) ||
              virtual_enrollments[student.id].any? do |virtual_klass|
                virtual_klass.id != klass.id &&
                  virtual_klass.semester_id == klass.semester_id &&
                  virtual_klass.subject_id == klass.subject_id
              end
            same_subject_names << student.identity_label if same_subject
          end
          enrolled += 1
          virtual_enrollments[student.id] << klass
        end

        {
          preview_enrolled: enrolled, preview_grade_skipped: grade_skipped,
          preview_skipped: skipped, preview_conflicts: conflict_labels,
          preview_same_subject: same_subject_names, preview_failed: failed
        }
      end

      def virtual_conflict_names(student_id, klass, virtual_enrollments)
        virtual_enrollments[student_id].filter_map do |virtual_klass|
          next if virtual_klass.equal?(klass) || (klass.id.present? && virtual_klass.id == klass.id)
          next unless virtual_klass.semester_id == klass.semester_id && virtual_klass.phase == klass.phase
          next unless ScheduleConflict.between?(klass, virtual_klass)

          virtual_klass.name
        end
      end

      def resolve_new_grade(raw, defaults, errors)
        raw_id = raw[:grade_id].presence || defaults[:grade_id]
        grade = raw_id ? @grades_by_id[raw_id.to_i] : nil
        if grade.blank?
          errors << "所选年级不存在或不属于本校区"
          return nil
        end
        unless @access.allowed_grade_ids.include?(grade.id)
          errors << "无权操作该年级的班级"
          return nil
        end

        grade
      end

      def resolve_new_genre(raw, defaults, errors)
        genre = raw[:genre].presence || defaults[:genre]
        genre = genre.to_s if genre
        unless SemesterKlass::GENRE_MAP.values.include?(genre)
          errors << "班型无效"
          return nil
        end
        unless @access.klass_genre_allowed?(genre)
          errors << "无权操作该班型的班级"
          return nil
        end

        genre
      end

      def resolve_new_phase(raw, defaults, errors)
        raw_value = raw[:phase].presence || defaults[:phase]
        phase = raw_value ? raw_value.to_i : nil
        unless SemesterKlass::PHASE_PREFIX.key?(phase)
          errors << "阶段无效"
          return nil
        end

        phase
      end

      def resolve_new_times(raw, defaults, errors)
        raw_value = raw[:times].presence || defaults[:times]
        value = raw_value.to_s
        times = value.match?(/\A\d+\z/) ? value.to_i : nil
        unless times && times.positive?
          errors << "课次必须为正整数"
          return nil
        end

        times
      end

      def resolve_new_teacher(raw, defaults, sample, grade, genre, errors)
        raw_id = raw[:teacher_id].presence || defaults[:teacher_id]
        return nil if raw_id.blank?

        teacher = @teachers_by_id[raw_id.to_i]
        if teacher.blank? || teacher.subject_id != sample.subject_id
          errors << "所选教师不存在、已存档或科目不符"
          return nil
        end
        if grade && genre && !teacher.covers?(grade.id, genre)
          errors << "该教师没有该年级 / 班型的带课权限"
          return nil
        end

        teacher
      end

      def resolve_new_classroom(raw, errors)
        raw_id = raw[:classroom_id].presence
        return nil if raw_id.blank?

        classroom = @classrooms_by_id[raw_id.to_i]
        if classroom.blank? || !raw_id.to_s.match?(/\A\d+\z/)
          errors << "所选教室不存在或不属于本校区"
          return nil
        end

        classroom
      end

      def resolve_new_time_slot(raw, errors)
        raw_id = raw[:time_slot_id].presence
        return nil if raw_id.blank?

        time_slot = @time_slots_by_id[raw_id.to_i]
        if time_slot.blank? || !raw_id.to_s.match?(/\A\d+\z/)
          errors << "所选时段不存在或不属于本校区"
          return nil
        end

        time_slot
      end

      def resolve_new_day_type(raw, errors)
        return nil unless @target_semester.weekend?

        value = raw[:day_type].presence
        return nil if value.blank?
        unless SemesterKlass::DAY_TYPES.include?(value.to_s)
          errors << "上课日无效"
          return nil
        end

        value.to_s
      end

      def next_free_seq(key)
        used = @used_seqs[key]
        candidate = used.keys.max.to_i + 1
        candidate = 1 if candidate <= 0
        candidate += 1 while candidate.to_s.include?("4") || used.key?(candidate)
        candidate
      end

      def normalize_groups(raw)
        return {} if raw.blank?

        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        hash.each_with_object({}) do |(key, fields), memo|
          fields_hash = fields.respond_to?(:to_unsafe_h) ? fields.to_unsafe_h : fields.to_h
          memo[key.to_s] = fields_hash.stringify_keys.each_with_object({}) do |(field, value), field_memo|
            next if value.nil? || value.to_s.strip.empty?

            field_memo[field.to_sym] = value.to_s.strip
          end
        end
      rescue NoMethodError
        {}
      end

      def truthy?(value)
        value.to_s.in?(%w[1 true on yes])
      end
  end
end
