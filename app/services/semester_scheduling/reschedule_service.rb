module SemesterScheduling
  # 学期交替排课：重排下一学期（目标学期）班级的上课时段 / 教室 / 上课日（只更新这三项）。
  # 不调用现有 update 动作（不强制 teacher_id、不触发 apply_students、不改 teacher/grade/phase/times/seq）。
  class RescheduleService
    class BlockedError < StandardError; end

    Plan = Struct.new(
      :items, :unchanged, :rejected, :hard_errors, :class_conflicts, :student_conflicts,
      :override_accepted, :unstarted_course_count, :started_course_count,
      :day_type_unstarted_count, :day_type_started_count, :selected_klass_ids,
      keyword_init: true
    ) do
      def blocking?
        hard_errors.any? || student_conflicts.any? ||
          (class_conflicts.any? && !override_accepted?) || items.empty?
      end

      def override_accepted?
        truthy = override_accepted
        truthy == true || truthy.to_s.in?(%w[1 true on yes])
      end

      def blocking_reasons
        reasons = hard_errors.dup
        student_conflicts.each { |conflict| reasons << "学员冲突硬拦截：#{conflict.detail_label}" }
        if class_conflicts.any? && !override_accepted
          reasons << "存在 #{class_conflicts.size} 条教师 / 教室冲突，请勾选「已知晓，仍然保存」后再保存"
        end
        reasons << "没有需要修改的班级" if items.empty? && reasons.empty?
        reasons.uniq
      end
    end

    Result = Struct.new(
      :items, :changed_count, :override_conflicts, :day_type_unstarted_count,
      :day_type_started_count, keyword_init: true
    )

    def initialize(campuse:, access:, semester:)
      @campuse = campuse
      @access = access
      @semester = semester
    end

    def build_plan(klass_ids:, unified: {}, changes: {}, override_conflicts: false)
      normalized_ids = Array(klass_ids).map(&:to_i).reject(&:zero?).uniq.sort
      unified_fields = normalize_field_hash(unified)
      changes_by_id = normalize_changes(changes)

      plan = Plan.new(
        items: [], unchanged: [], rejected: [], hard_errors: [], class_conflicts: [],
        student_conflicts: [], override_accepted: truthy?(override_conflicts),
        unstarted_course_count: 0, started_course_count: 0,
        day_type_unstarted_count: 0, day_type_started_count: 0,
        selected_klass_ids: normalized_ids
      )
      if normalized_ids.empty?
        plan.hard_errors << "请先选择要调整的班级"
        return plan
      end

      all_klasses = SemesterKlass.where(campuse_id: @campuse.id, semester_id: @semester.id)
        .includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot, :campuse).order(:id).to_a
      by_id = all_klasses.index_by(&:id)
      missing = normalized_ids.reject { |id| by_id.key?(id) }
      raise ActiveRecord::RecordNotFound, "SemesterKlass not found" if missing.any?

      @semester_classes = all_klasses
      @classrooms_by_id = @campuse.classrooms.index_by(&:id)
      @time_slots_by_id = @campuse.time_slots.index_by(&:id)

      items = []
      final_by_id = all_klasses.index_by(&:id)

      normalized_ids.each do |klass_id|
        stored = by_id[klass_id]
        unless @access.allowed_grade_ids.include?(stored.grade_id)
          plan.rejected << { klass_id: klass_id, klass_name: nil, reason: "无权操作该年级的班级", hard: true }
          plan.hard_errors << "班级 ##{klass_id} 无权操作（不在授权年级范围）"
          next
        end

        resolved = resolve_changes(stored, unified_fields, changes_by_id[klass_id.to_s] || {})
        if resolved[:errors].any?
          reason = resolved[:errors].join("；")
          plan.rejected << { klass_id: klass_id, klass_name: stored.name, reason: reason, hard: true }
          plan.hard_errors << "班级 #{stored.name}：#{reason}"
          next
        end

        after = resolved[:after]
        changed_fields = []
        changed_fields << :time_slot_id if after[:time_slot_id] != stored.time_slot_id
        changed_fields << :classroom_id if after[:classroom_id] != stored.classroom_id
        changed_fields << :day_type if after[:day_type] != stored.day_type
        if changed_fields.empty?
          plan.unchanged << { klass: stored, klass_name: stored.name, reason: "所选字段与当前值一致，无需修改" }
          next
        end

        proposed = build_proposed(
          stored, time_slot_id: after[:time_slot_id], classroom_id: after[:classroom_id], day_type: after[:day_type]
        )
        item = {
          klass: stored, klass_id: stored.id, klass_name: stored.name, proposed: proposed,
          before: snapshot(stored.time_slot, stored.classroom, stored.day_type),
          after: snapshot(proposed.time_slot, proposed.classroom, proposed.day_type),
          attr_before: {
            time_slot_id: stored.time_slot_id, classroom_id: stored.classroom_id, day_type: stored.day_type
          },
          attr_after: after,
          changed_fields: changed_fields,
          teacher_classroom_conflicts: [], student_conflicts: [],
          unstarted_course_count: 0, started_course_count: 0
        }
        items << item
        final_by_id[klass_id] = proposed
      end

      plan.items = items.sort_by { |item| item[:klass_id] }

      # 教师 / 教室班级级冲突：对照全量最终状态（含本批改后的其它班）
      plan.items.each do |item|
        others = final_by_id.values.reject { |klass| klass.id == item[:klass_id] }
        conflicts = ConflictChecker.klass_conflicts(item[:proposed], against: others)
        item[:teacher_classroom_conflicts] = conflicts
        plan.class_conflicts.concat(conflicts)
      end
      plan.class_conflicts = plan.class_conflicts.uniq

      check_student_conflicts(plan, final_by_id)
      count_courses(plan)
      plan
    end

    def execute(plan)
      raise BlockedError, plan.blocking_reasons.join("；") if plan.blocking?

      result = Result.new(
        items: [], changed_count: 0,
        override_conflicts: plan.override_accepted? ? plan.class_conflicts.map(&:as_json) : [],
        day_type_unstarted_count: plan.day_type_unstarted_count,
        day_type_started_count: plan.day_type_started_count
      )

      ActiveRecord::Base.transaction do
        plan.items.sort_by { |item| item[:klass_id] }.each do |item|
          klass = item[:klass]
          updates = {}
          updates[:time_slot_id] = item[:attr_after][:time_slot_id] if item[:changed_fields].include?(:time_slot_id)
          updates[:classroom_id] = item[:attr_after][:classroom_id] if item[:changed_fields].include?(:classroom_id)
          updates[:day_type] = item[:attr_after][:day_type] if item[:changed_fields].include?(:day_type)
          klass.update!(updates) if updates.any?
          result.changed_count += 1
          result.items << {
            klass_id: klass.id, klass_name: klass.name,
            before: item[:before], after: item[:after], changed_fields: item[:changed_fields]
          }
        end
      end

      result
    end

    private
      def resolve_changes(stored, unified_fields, change_fields)
        errors = []
        after = { time_slot_id: stored.time_slot_id, classroom_id: stored.classroom_id, day_type: stored.day_type }

        raw_slot = presence(change_fields[:time_slot_id])
        raw_slot = presence(unified_fields[:time_slot_id]) if raw_slot.nil?
        if raw_slot
          slot_id = parse_integer(raw_slot)
          slot = slot_id ? @time_slots_by_id[slot_id] : nil
          if slot.blank?
            errors << "所选时段不存在或不属于本校区"
          else
            after[:time_slot_id] = slot.id
          end
        end

        raw_classroom = presence(change_fields[:classroom_id])
        raw_classroom = presence(unified_fields[:classroom_id]) if raw_classroom.nil?
        if raw_classroom
          classroom_id = parse_integer(raw_classroom)
          classroom = classroom_id ? @classrooms_by_id[classroom_id] : nil
          if classroom.blank?
            errors << "所选教室不存在或不属于本校区"
          else
            after[:classroom_id] = classroom.id
          end
        end

        raw_day_type = presence(change_fields[:day_type])
        raw_day_type = presence(unified_fields[:day_type]) if raw_day_type.nil?
        if raw_day_type
          if @semester.weekend?
            if SemesterKlass::DAY_TYPES.include?(raw_day_type.to_s)
              after[:day_type] = raw_day_type.to_s
            else
              errors << "上课日无效"
            end
          else
            errors << "目标学期不是周末学期，不能修改上课日"
          end
        end

        { after: after, errors: errors }
      end

      def build_proposed(stored, time_slot_id:, classroom_id:, day_type:)
        proposed = SemesterKlass.new(
          stored.attributes.except("id", "created_at", "updated_at").merge(
            "time_slot_id" => time_slot_id,
            "classroom_id" => classroom_id,
            "day_type" => day_type
          )
        )
        proposed.id = stored.id
        proposed.association(:semester).target = stored.semester
        proposed.association(:campuse).target = stored.campuse
        proposed.association(:grade).target = stored.grade
        proposed.association(:subject).target = stored.subject
        proposed.association(:teacher).target = stored.teacher
        proposed.association(:time_slot).target = time_slot_id ? @time_slots_by_id[time_slot_id] : nil
        proposed.association(:classroom).target = classroom_id ? @classrooms_by_id[classroom_id] : nil
        proposed
      end

      def snapshot(time_slot, classroom, day_type)
        {
          time_slot_id: time_slot&.id,
          time_slot_label: time_slot ? time_slot.label : "未指定",
          classroom_id: classroom&.id,
          classroom_label: classroom ? classroom.name : "未指定",
          day_type: day_type,
          day_type_label: day_type.present? ? SemesterKlass::DAY_TYPE_LABELS[day_type] || day_type : "未指定"
        }
      end

      def check_student_conflicts(plan, final_by_id)
        schedule_changed_items = plan.items.select do |item|
          item[:changed_fields].include?(:time_slot_id) || item[:changed_fields].include?(:day_type)
        end
        return if schedule_changed_items.empty?

        candidate_ids = schedule_changed_items.map { |item| item[:klass_id] }
        roster_by_klass = Hash.new { |hash, key| hash[key] = [] }
        KlassStudent.active.where(semester_klass_id: candidate_ids, status: "in")
          .pluck(:semester_klass_id, :student_id)
          .each { |klass_id, student_id| roster_by_klass[klass_id] << student_id }
        return if roster_by_klass.empty?

        student_ids = roster_by_klass.values.flatten.uniq
        all_class_ids = final_by_id.keys
        memberships = Hash.new { |hash, key| hash[key] = [] }
        KlassStudent.active.where(student_id: student_ids, status: "in", semester_klass_id: all_class_ids)
          .pluck(:student_id, :semester_klass_id)
          .each { |student_id, klass_id| memberships[student_id] << klass_id }
        students_by_id = Student.where(id: student_ids).index_by(&:id)

        schedule_changed_items.each do |item|
          candidate = item[:proposed]
          roster = roster_by_klass[item[:klass_id]]
          roster.sort.each do |student_id|
            other_ids = memberships[student_id].uniq.reject { |klass_id| klass_id == item[:klass_id] }
            other_ids.each do |other_id|
              other = final_by_id[other_id]
              next unless other
              next unless ScheduleConflict.between?(candidate, other)

              student = students_by_id[student_id]
              conflict = ConflictChecker::Conflict.new(
                type: "student",
                object_name: student&.identity_label || "学员 ##{student_id}",
                klass_id: other.id,
                klass_name: other.name,
                candidate_klass_id: item[:klass_id],
                candidate_klass_name: candidate.name,
                candidate_phase: candidate.phase,
                student_id: student_id,
                detail: "学员 #{student&.identity_label || "##{student_id}"} 在同学期同阶段已加入班级 #{other.name}，时段重叠"
              )
              item[:student_conflicts] << conflict
            end
          end
          item[:student_conflicts] = item[:student_conflicts].uniq { |c| [ c.student_id, c.klass_id ] }
          plan.student_conflicts.concat(item[:student_conflicts])
        end
        plan.student_conflicts = plan.student_conflicts.uniq { |c| [ c.candidate_klass_id, c.student_id, c.klass_id ] }
      end

      def count_courses(plan)
        changed_ids = plan.items.map { |item| item[:klass_id] }
        return if changed_ids.empty?

        totals = Course.where(semester_klass_id: changed_ids).group(:semester_klass_id).count
        started = Course.where(semester_klass_id: changed_ids).where.not(start_date: nil)
          .group(:semester_klass_id).count
        day_type_changed_ids = plan.items.select { |item| item[:changed_fields].include?(:day_type) }
          .map { |item| item[:klass_id] }

        plan.items.each do |item|
          klass_id = item[:klass_id]
          item[:unstarted_course_count] = totals.fetch(klass_id, 0) - started.fetch(klass_id, 0)
          item[:started_course_count] = started.fetch(klass_id, 0)
          item[:day_type_changed] = day_type_changed_ids.include?(klass_id)
        end
        plan.unstarted_course_count = plan.items.sum { |item| item[:unstarted_course_count] }
        plan.started_course_count = plan.items.sum { |item| item[:started_course_count] }
        plan.day_type_unstarted_count = plan.items.select { |item| item[:day_type_changed] }.sum { |item| item[:unstarted_course_count] }
        plan.day_type_started_count = plan.items.select { |item| item[:day_type_changed] }.sum { |item| item[:started_course_count] }
      end

      def normalize_field_hash(raw)
        return {} if raw.blank?

        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        hash.stringify_keys.each_with_object({}) do |(key, value), memo|
          next if value.nil? || value.to_s.strip.empty?

          memo[key.to_sym] = value.to_s.strip
        end
      rescue NoMethodError
        {}
      end

      def normalize_changes(raw)
        return {} if raw.blank?

        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        hash.each_with_object({}) do |(klass_id, fields), memo|
          memo[klass_id.to_s] = normalize_field_hash(fields)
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
