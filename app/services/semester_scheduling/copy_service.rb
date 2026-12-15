module SemesterScheduling
  # 学期交替排课：批量复制当前学期班级到下一学期。
  # 同时抽出现有单班复制的名单 / 回填 / 增量规则供两处共用；单班 copy_create 的外部行为保持不变。
  class CopyService
    class BlockedError < StandardError; end

    Plan = Struct.new(
      :items, :rejected, :hard_errors, :class_conflicts, :override_accepted,
      :student_scope, :unified, :overrides, :selected_source_ids,
      keyword_init: true
    ) do
      def blocking?
        hard_errors.any? || (class_conflicts.any? && !override_accepted) || items.empty?
      end

      def blocking_reasons
        reasons = hard_errors.dup
        if class_conflicts.any? && !override_accepted
          reasons << "存在 #{class_conflicts.size} 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再执行"
        end
        reasons << "没有可执行的复制班级" if items.empty? && reasons.empty?
        reasons
      end

      def skippable_rejected
        rejected.reject { |entry| entry[:hard] }
      end

      def override_accepted?
        truthy = override_accepted
        truthy == true || truthy.to_s.in?(%w[1 true on yes])
      end
    end

    Result = Struct.new(
      :items, :source_klasses, :target_klass_ids, :created_count, :incremental_count,
      :enrolled_count, :new_enrolled_count, :incremental_added_count, :grade_skipped_count,
      :conflict_labels, :same_subject_names, :failed_count, :override_conflicts,
      keyword_init: true
    ) do
      def conflict_count
        conflict_labels.size
      end
    end

    class << self
      # 复制的学员名单只来自本班在目标学期的预留；可限定全部 / 仅已缴
      def roster_reservations(source, target_semester, student_scope: "all")
        return Reservation.none if source.blank? || target_semester.blank?

        scope = Reservation.where(semester_id: target_semester.id, source_semester_klass_id: source.id)
        scope = scope.where(paid: true) if student_scope.to_s == "paid"
        scope.includes(:student)
      end

      def source_reserved?(source, target_semester)
        source.present? && target_semester.present? &&
          Reservation.where(semester_id: target_semester.id, source_semester_klass_id: source.id).exists?
      end

      def copied_klass_for(source_id, target_semester, campuse: nil)
        scope = SemesterKlass.where(semester_id: target_semester.id, source_semester_klass_id: source_id)
        scope = scope.where(campuse_id: campuse.id) if campuse
        scope.order(:id).first
      end

      # 复制进班后把对应的待分班预留指向复制出的班级
      def mark_reservation_generated(reservation, klass)
        return if reservation.blank? || reservation.generated?

        reservation.update!(semester_klass_id: klass.id, teacher: klass.teacher)
      end

      # 新建复制班后的入班循环：年级一致 -> 时段冲突跳过 -> 同科目提醒 -> join_klass -> 回填预留
      def enroll_roster(klass, reservations)
        by_student = reservations.index_by(&:student_id)
        students = Student.where(
          id: by_student.keys, campuse_id: klass.campuse_id, grade_id: klass.grade_id
        ).order(:id).to_a
        same_subject_names = []
        conflict_labels = []
        enrolled = 0
        failed = 0

        students.each do |student|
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

          same_subject_names << student.identity_label if conflict
          mark_reservation_generated(by_student[student.id], klass)
          enrolled += 1
        end

        {
          enrolled: enrolled,
          grade_skipped: by_student.size - students.size,
          same_subject_names: same_subject_names,
          conflict_labels: conflict_labels,
          failed: failed
        }
      end

      # 已复制过的班级只补新预留、尚未入班的学员，不改目标班班级信息
      def add_new_reserved_students(source:, copied_klass:, target_semester:, student_scope: "all")
        reservations = roster_reservations(source, target_semester, student_scope: student_scope).index_by(&:student_id)
        enrolled_ids = copied_klass.klass_students.pluck(:student_id)
        added = 0
        failed = 0
        conflict_labels = []
        Student.where(
          id: reservations.keys - enrolled_ids, campuse_id: copied_klass.campuse_id, grade_id: copied_klass.grade_id
        ).order(:id).each do |student|
          conflict_names = ScheduleConflict.conflicting_klass_names(student, copied_klass)
          if conflict_names.any?
            conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）"
            next
          end

          unless student.join_klass(copied_klass, course_seq: 1)
            failed += 1
            next
          end

          added += 1
        end
        enrolled_ids = copied_klass.klass_students.pluck(:student_id).to_set
        reservations.each_value do |reservation|
          mark_reservation_generated(reservation, copied_klass) if enrolled_ids.include?(reservation.student_id)
        end
        { added: added, conflict_labels: conflict_labels, failed: failed }
      end
    end

    def initialize(campuse:, user:, access:, target_semester:, source_semester:)
      @campuse = campuse
      @user = user
      @access = access
      @target_semester = target_semester
      @source_semester = source_semester
    end

    # 构建预览计划：校验权限 / 字段 / 序号 / 冲突，并模拟入班结果；不写库
    def build_plan(source_ids:, student_scope: "all", unified: {}, overrides: {}, override_conflicts: false)
      normalized_ids = Array(source_ids).map(&:to_i).reject(&:zero?).uniq.sort
      normalized_scope = student_scope.to_s == "paid" ? "paid" : "all"
      normalized_unified = normalize_field_hash(unified)
      normalized_overrides = normalize_overrides(overrides)

      plan = Plan.new(
        items: [], rejected: [], hard_errors: [], class_conflicts: [],
        override_accepted: truthy?(override_conflicts),
        student_scope: normalized_scope, unified: normalized_unified, overrides: normalized_overrides,
        selected_source_ids: normalized_ids
      )
      return plan if normalized_ids.empty?

      sources = load_sources(normalized_ids)
      rate_results = RateQuery.new(
        campuse: @campuse, source_semester: @source_semester, target_semester: @target_semester,
        klasses: sources, threshold: @campuse.reserve_rate_threshold,
        thresholds: ReserveRateRule.threshold_map(campuse: @campuse, semester: @source_semester, klasses: sources)
      ).results

      prepare_batch_context(sources)
      virtual_enrollments = Hash.new { |hash, key| hash[key] = [] }

      sources.sort_by(&:id).each do |source|
        build_item_for_source(source, plan, rate_results, virtual_enrollments)
      end

      plan.items.sort_by! { |item| item[:source_id] }
      plan.class_conflicts = plan.items.flat_map { |item| item[:conflicts] || [] }
      plan
    end

    # 整批一个事务：班级级 / 系统异常整批回滚；学员级跳过不回滚
    def execute(plan)
      raise BlockedError, plan.blocking_reasons.join("；") if plan.blocking?

      result = Result.new(
        items: [], source_klasses: [], target_klass_ids: [], created_count: 0, incremental_count: 0,
        enrolled_count: 0, new_enrolled_count: 0, incremental_added_count: 0, grade_skipped_count: 0,
        conflict_labels: [], same_subject_names: [], failed_count: 0,
        override_conflicts: plan.override_accepted? ? plan.class_conflicts.map(&:as_json) : []
      )

      ActiveRecord::Base.transaction do
        plan.items.each do |item|
          source = item[:source]
          if item[:action] == :incremental
            outcome = self.class.add_new_reserved_students(
              source: source, copied_klass: item[:copied_klass],
              target_semester: @target_semester, student_scope: plan.student_scope
            )
            result.incremental_count += 1
            result.incremental_added_count += outcome[:added]
            result.failed_count += outcome[:failed]
            result.conflict_labels.concat(outcome[:conflict_labels])
            result.items << item.merge(
              action: :incremental, klass: item[:copied_klass],
              added: outcome[:added], failed: outcome[:failed], conflict_labels: outcome[:conflict_labels]
            )
            result.source_klasses << source
            result.target_klass_ids << item[:copied_klass].id
          else
            klass = SemesterKlass.new(item[:attrs])
            klass.save!
            outcome = self.class.enroll_roster(klass, item[:roster])
            result.created_count += 1
            result.new_enrolled_count += outcome[:enrolled]
            result.grade_skipped_count += outcome[:grade_skipped]
            result.conflict_labels.concat(outcome[:conflict_labels])
            result.same_subject_names.concat(outcome[:same_subject_names])
            result.failed_count += outcome[:failed]
            result.items << item.merge(action: :create, klass: klass, outcome: outcome)
            result.source_klasses << source
            result.target_klass_ids << klass.id
          end
        end
      end

      result.enrolled_count = result.new_enrolled_count + result.incremental_added_count
      result
    end

    private
      def load_sources(ids)
        scope = SemesterKlass.where(campuse_id: @campuse.id, semester_id: @source_semester.id)
        sources = scope.includes(:grade, :subject, :teacher, :classroom, :time_slot, :semester)
          .where(id: ids).to_a
        if sources.size != ids.size
          raise ActiveRecord::RecordNotFound, "SemesterKlass not found"
        end

        sources
      end

      def prepare_batch_context(sources)
        @target_klasses = SemesterKlass.where(semester_id: @target_semester.id, campuse_id: @campuse.id)
          .includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot).to_a
        @target_klasses_by_id = ConflictChecker.index_by_id(@target_klasses)
        @used_seqs = Hash.new { |hash, key| hash[key] = {} }
        @target_klasses.each do |klass|
          key = [ klass.grade_id, klass.subject_id, klass.genre, klass.phase ]
          @used_seqs[key][klass.seq] = klass.name
        end
        @planned_klasses = []
        @grades_by_id = @campuse.grades.index_by(&:id)
        @teachers_by_id = @campuse.teachers.includes(:subject).index_by(&:id)
        @classrooms_by_id = @campuse.classrooms.index_by(&:id)
        @time_slots_by_id = @campuse.time_slots.index_by(&:id)

        copied_ids = @target_klasses.select { |k| k.source_semester_klass_id.present? }.map(&:id)
        @active_enrollment_ids = Hash.new { |hash, key| hash[key] = [] }
        if copied_ids.any?
          KlassStudent.active.where(semester_klass_id: copied_ids).pluck(:semester_klass_id, :student_id)
            .each { |klass_id, student_id| @active_enrollment_ids[klass_id] << student_id }
        end
      end

      def build_item_for_source(source, plan, rate_results, virtual_enrollments)
        unless @access.allowed_grade_ids.include?(source.grade_id)
          plan.rejected << { source_id: source.id, source_name: nil, reason: "无权复制该班级（不在授权年级范围）", hard: true }
          plan.hard_errors << "来源班 ##{source.id} 无权复制（不在授权年级范围）"
          return
        end

        if @access.grade_director? && !@access.owns_klass?(source)
          plan.rejected << { source_id: source.id, source_name: source.name, reason: "只能复制自己负责的班级", hard: true }
          plan.hard_errors << "来源班 #{source.name} 只能复制自己负责的班级"
          return
        end

        unless @access.klass_genre_allowed?(source.genre)
          plan.rejected << { source_id: source.id, source_name: source.name, reason: "无权操作该班型的班级", hard: true }
          plan.hard_errors << "来源班 #{source.name} 无权操作该班型的班级"
          return
        end

        rate = rate_results[source.id]
        if rate.zero_active?
          plan.rejected << { source_id: source.id, source_name: source.name, reason: "无在班学员，不参与批量复制", hard: false }
          return
        end

        if rate.copied_klass_id
          copied = @target_klasses_by_id[rate.copied_klass_id]
          build_incremental_item(source, copied, plan, virtual_enrollments)
        else
          build_create_item(source, plan, virtual_enrollments)
        end
      end

      def build_incremental_item(source, copied, plan, virtual_enrollments)
        roster = self.class.roster_reservations(source, @target_semester, student_scope: plan.student_scope).to_a
        enrolled_ids = @active_enrollment_ids[copied.id]
        new_by_student = roster.index_by(&:student_id).except(*enrolled_ids)
        students = Student.where(
          id: new_by_student.keys, campuse_id: copied.campuse_id, grade_id: copied.grade_id
        ).order(:id).to_a
        added = 0
        conflict_labels = []
        failed = 0
        has_first_course = Course.exists?(semester_klass_id: copied.id, seq: 1)

        students.each do |student|
          conflict_names = ScheduleConflict.conflicting_klass_names(student, copied) +
            virtual_conflict_names(student.id, copied, virtual_enrollments)
          if conflict_names.any?
            conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）"
            next
          end
          unless has_first_course
            failed += 1
            next
          end

          added += 1
          virtual_enrollments[student.id] << copied
        end

        plan.items << {
          source: source, source_id: source.id, source_name: source.name, action: :incremental,
          copied_klass: copied, klass: copied, roster_count: roster.size,
          preview_increment_added: added, preview_increment_conflicts: conflict_labels,
          preview_failed: failed, conflicts: []
        }
      end

      def build_create_item(source, plan, virtual_enrollments)
        unless self.class.source_reserved?(source, @target_semester)
          plan.rejected << { source_id: source.id, source_name: source.name, reason: "目标学期没有预留学员，无法复制", hard: false }
          return
        end

        roster = self.class.roster_reservations(source, @target_semester, student_scope: plan.student_scope).to_a
        if roster.empty?
          reason = plan.student_scope == "paid" ? "目标学期没有已缴预留学员，无法复制" : "目标学期没有预留学员，无法复制"
          plan.rejected << { source_id: source.id, source_name: source.name, reason: reason, hard: false }
          return
        end

        override = plan.overrides[source.id.to_s] || {}
        unified = plan.unified
        errors = []

        grade = resolve_grade(source, override, errors)
        genre = resolve_genre(source, override, errors)
        phase = resolve_phase(source, override, errors)
        times = resolve_times(source, override, errors)
        teacher = resolve_teacher(source, override, grade, genre, errors)
        subject = teacher&.subject
        classroom = resolve_classroom(source, override, unified, errors)
        time_slot = resolve_time_slot(source, override, unified, errors)
        day_type = resolve_day_type(source, override, unified, errors)

        if errors.any?
          plan.rejected << { source_id: source.id, source_name: source.name, reason: errors.join("；"), hard: true }
          plan.hard_errors << "来源班 #{source.name}：#{errors.join("；")}"
          return
        end

        key = [ grade.id, subject.id, genre, phase ]
        seq_info = resolve_seq(source, override, key, errors)
        if errors.any?
          plan.rejected << { source_id: source.id, source_name: source.name, reason: errors.join("；"), hard: true }
          plan.hard_errors << "来源班 #{source.name}：#{errors.join("；")}"
          return
        end

        attrs = {
          semester: @target_semester, campuse: @campuse, grade: grade, subject: subject,
          teacher: teacher, genre: genre, phase: phase, times: times, seq: seq_info[:seq],
          classroom: classroom, time_slot: time_slot, day_type: day_type,
          source_semester_klass: source, created_by: @user,
          grade_director: GradeDirectorClassOwnership.owner_for(@campuse.id, grade.id, genre)
        }
        candidate = SemesterKlass.new(attrs)
        unless candidate.valid?
          reason = candidate.errors.full_messages.join("；")
          plan.rejected << { source_id: source.id, source_name: source.name, reason: reason, hard: true }
          plan.hard_errors << "来源班 #{source.name}：#{reason}"
          return
        end

        @used_seqs[key][seq_info[:seq]] = candidate.name

        conflicts = ConflictChecker.klass_conflicts(candidate, against: @target_klasses + @planned_klasses)
        @planned_klasses << candidate

        preview = simulate_enroll(candidate, roster, virtual_enrollments)
        plan.items << {
          source: source, source_id: source.id, source_name: source.name, action: :create,
          klass: candidate, attrs: attrs, roster: roster, roster_count: roster.size,
          grade: grade, genre: genre, phase: phase, times: times, teacher: teacher, subject: subject,
          classroom_id: classroom&.id, time_slot_id: time_slot&.id, day_type: day_type, seq: seq_info[:seq],
          manual_seq: seq_info[:manual?], conflicts: conflicts,
          preview_enrolled: preview[:enrolled], preview_grade_skipped: preview[:grade_skipped],
          preview_same_subject: preview[:same_subject_names],
          preview_conflicts: preview[:conflict_labels], preview_failed: preview[:failed]
        }
      end

      def simulate_enroll(klass, roster, virtual_enrollments)
        by_student = roster.index_by(&:student_id)
        students = Student.where(
          id: by_student.keys, campuse_id: klass.campuse_id, grade_id: klass.grade_id
        ).order(:id).to_a
        enrolled = 0
        same_subject_names = []
        conflict_labels = []

        students.each do |student|
          conflict_names = ScheduleConflict.conflicting_klass_names(student, klass) +
            virtual_conflict_names(student.id, klass, virtual_enrollments)
          if conflict_names.any?
            conflict_labels << "#{student.identity_label}（#{conflict_names.join("、")}）"
            next
          end

          same_subject = student.enrolled_in_same_subject?(klass) ||
            virtual_enrollments[student.id].any? do |virtual_klass|
              virtual_klass.semester_id == klass.semester_id &&
                virtual_klass.subject_id == klass.subject_id &&
                virtual_klass.id != klass.id
            end
          same_subject_names << student.identity_label if same_subject
          enrolled += 1
          virtual_enrollments[student.id] << klass
        end

        {
          enrolled: enrolled,
          grade_skipped: by_student.size - students.size,
          same_subject_names: same_subject_names,
          conflict_labels: conflict_labels,
          failed: 0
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

      def resolve_grade(source, override, errors)
        raw = presence(override[:grade_id])
        grade_id = raw ? parse_integer(raw) : source.grade_id
        grade = grade_id ? @grades_by_id[grade_id] : nil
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

      def resolve_genre(source, override, errors)
        raw = presence(override[:genre])
        genre = raw ? raw.to_s : source.genre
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

      def resolve_phase(source, override, errors)
        raw = presence(override[:phase])
        phase = raw ? parse_integer(raw) : source.phase
        unless SemesterKlass::PHASE_PREFIX.key?(phase)
          errors << "阶段无效"
          return nil
        end

        phase
      end

      def resolve_times(source, override, errors)
        raw = presence(override[:times])
        times = raw ? parse_integer(raw) : source.times
        unless times && times.positive?
          errors << "课次必须为正整数"
          return nil
        end

        times
      end

      def resolve_teacher(source, override, grade, genre, errors)
        raw = presence(override[:teacher_id])
        teacher_id = raw ? parse_integer(raw) : source.teacher_id
        teacher = teacher_id ? @teachers_by_id[teacher_id] : nil
        if teacher.blank?
          errors << "所选教师不存在或不属于本校区"
          return nil
        end
        if grade && genre && !teacher.covers?(grade.id, genre)
          errors << "该教师没有该年级 / 班型的带课权限"
          return nil
        end

        teacher
      end

      def resolve_classroom(source, override, unified, errors)
        raw = presence(override[:classroom_id])
        raw = presence(unified[:classroom_id]) if raw.nil?
        if raw
          id = parse_integer(raw)
          classroom = id && id.positive? ? @classrooms_by_id[id] : nil
          if classroom.blank?
            errors << "所选教室不存在或不属于本校区"
            return nil
          end

          return classroom
        end

        id = source.classroom_id
        return nil if id.blank?

        @classrooms_by_id[id]
      end

      def resolve_time_slot(source, override, unified, errors)
        raw = presence(override[:time_slot_id])
        raw = presence(unified[:time_slot_id]) if raw.nil?
        if raw
          id = parse_integer(raw)
          time_slot = id && id.positive? ? @time_slots_by_id[id] : nil
          if time_slot.blank?
            errors << "所选时段不存在或不属于本校区"
            return nil
          end

          return time_slot
        end

        id = source.time_slot_id
        return nil if id.blank?

        @time_slots_by_id[id]
      end

      def resolve_day_type(source, override, unified, errors)
        return nil unless @target_semester.weekend?

        raw = presence(override[:day_type])
        raw = presence(unified[:day_type]) if raw.nil?
        value = raw ? raw.to_s : source.day_type.presence
        return nil if value.blank?
        unless SemesterKlass::DAY_TYPES.include?(value)
          errors << "上课日无效"
          return nil
        end

        value
      end

      def resolve_seq(source, override, key, errors)
        raw = presence(override[:seq])
        if raw.nil?
          seq = next_free_seq(key)
          return { seq: seq, manual?: false }
        end

        unless raw.to_s.match?(/\A\d+\z/)
          errors << "班级序号必须为正整数"
          return { seq: nil, manual?: true }
        end
        seq = raw.to_i
        if seq <= 0
          errors << "班级序号必须为正整数"
          return { seq: nil, manual?: true }
        end
        if seq.to_s.include?("4")
          errors << "班级序号不能包含 4"
          return { seq: nil, manual?: true }
        end

        if (other_name = @used_seqs[key][seq]).present?
          suggested = next_free_seq(key)
          errors << "指定的序号 #{seq} 与已有班级 #{other_name} 冲突，建议使用序号 #{suggested}"
          return { seq: nil, manual?: true }
        end

        { seq: seq, manual?: true }
      end

      def next_free_seq(key)
        used = @used_seqs[key]
        candidate = used.keys.max.to_i + 1
        candidate = 1 if candidate <= 0
        candidate += 1 while candidate.to_s.include?("4") || used.key?(candidate)
        candidate
      end

      def normalize_field_hash(raw)
        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        hash.stringify_keys.each_with_object({}) do |(key, value), memo|
          next if value.nil? || value.to_s.strip.empty?

          memo[key.to_sym] = value.to_s.strip
        end
      rescue NoMethodError
        {}
      end

      def normalize_overrides(raw)
        return {} if raw.blank?

        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        hash.each_with_object({}) do |(source_id, fields), memo|
          normalized = normalize_field_hash(fields)
          memo[source_id.to_s] = normalized if normalized.any?
        end
      rescue NoMethodError
        {}
      end

      def presence(value)
        return nil if value.nil?

        str = value.to_s.strip
        str.empty? ? nil : str
      end

      def parse_integer(raw)
        return nil unless raw.to_s.match?(/\A-?\d+\z/)

        raw.to_i
      end

      def truthy?(value)
        value.to_s.in?(%w[1 true on yes])
      end
  end
end
