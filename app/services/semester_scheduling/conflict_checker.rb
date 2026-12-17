module SemesterScheduling
  # 学期交替排课的冲突检查：学员冲突沿用 ScheduleConflict 口径；
  # 新增教师 / 教室班级级检查（同 campuse + 同学期同阶段 + 双方有默认时段 + 时段重叠 + 可能同天；一期 / 二期互不冲突）。
  class ConflictChecker
    Conflict = Struct.new(
      :type, :object_name, :klass_id, :klass_name,
      :candidate_klass_id, :candidate_klass_name, :candidate_phase,
      :student_id, :detail, keyword_init: true
    ) do
      def teacher?
        type == "teacher"
      end

      def classroom?
        type == "classroom"
      end

      def student?
        type == "student"
      end

      def overridable?
        teacher? || classroom?
      end

      def type_label
        { "teacher" => "教师冲突", "classroom" => "教室冲突", "student" => "学员冲突" }.fetch(type, "冲突")
      end

      def label
        "#{type_label}：#{object_name}（冲突班：#{klass_name}）"
      end

      def detail_label
        detail.presence || label
      end

      def as_json(_options = nil)
        {
          type: type,
          object: object_name,
          candidate_klass_id: candidate_klass_id,
          candidate_klass_name: candidate_klass_name,
          candidate_phase: candidate_phase,
          klass_id: klass_id,
          klass_name: klass_name,
          detail: detail_label
        }.compact
      end
    end

    # 目标班（新建或改后）与若干他班的教师 / 教室冲突
    def self.klass_conflicts(candidate, against:)
      return [] if candidate.time_slot.blank? || candidate.semester.blank?

      conflicts = []
      against.each do |other|
        next if other.equal?(candidate)
        next if candidate.id.present? && other.id == candidate.id
        next unless same_semester_scope?(candidate, other)
        next if other.time_slot.blank?
        next unless ScheduleConflict.same_day_possible?(candidate, other)
        next unless ScheduleConflict.slot_overlap?(candidate.time_slot, other.time_slot)

        if candidate.teacher_id.present? && candidate.teacher_id == other.teacher_id
          conflicts << build_conflict(
            "teacher", candidate, other,
            object_name: candidate.teacher&.name || other.teacher&.name || "教师 ##{candidate.teacher_id}",
            detail: "教师 #{candidate.teacher&.name || other.teacher&.name} 在相同时段已有班级 #{other.name}"
          )
        end

        if candidate.classroom_id.present? && candidate.classroom_id == other.classroom_id
          conflicts << build_conflict(
            "classroom", candidate, other,
            object_name: candidate.classroom&.name || other.classroom&.name || "教室 ##{candidate.classroom_id}",
            detail: "教室 #{candidate.classroom&.name || other.classroom&.name} 在相同时段已被班级 #{other.name} 占用"
          )
        end
      end
      conflicts
    end

    # 批量分级：{ klass_id => [Conflict, ...] }，只保留有冲突的班；班级之间互检（against 即自身集合）
    # 先按 校区 / 学期 / 阶段 / 教师 / 教室 建索引，只比较可能冲突的班级，避免整表两两比较
    def self.batch_by_klass(klasses)
      list = Array(klasses)
      return {} if list.empty?

      entries = list.each_with_index.map do |klass, index|
        semester = klass.semester
        slot = klass.time_slot
        {
          klass: klass, index: index,
          campuse_id: klass.campuse_id, semester_id: klass.semester_id, phase: klass.phase,
          teacher_id: klass.teacher_id, classroom_id: klass.classroom_id, day_type: klass.day_type,
          daily: semester&.daily? || false, semester_present: semester.present?,
          time_slot_present: slot.present?, slot_start: slot&.start_time, slot_end: slot&.end_time
        }
      end

      conflicts_by_id = {}
      entries.group_by { |entry| [ entry[:campuse_id], entry[:semester_id], entry[:phase] ] }.each_value do |group|
        by_teacher = group.select { |entry| entry[:teacher_id].present? }.group_by { |entry| entry[:teacher_id] }
        by_classroom = group.select { |entry| entry[:classroom_id].present? }.group_by { |entry| entry[:classroom_id] }

        group.each do |candidate|
          next unless candidate[:semester_present] && candidate[:time_slot_present]

          others = []
          others.concat(by_teacher[candidate[:teacher_id]]) if candidate[:teacher_id].present?
          others.concat(by_classroom[candidate[:classroom_id]]) if candidate[:classroom_id].present?
          next if others.empty?

          conflicts = collect_batch_conflicts(candidate, others.uniq.sort_by { |entry| entry[:index] })
          conflicts_by_id[candidate[:klass].id] = conflicts if conflicts.any?
        end
      end
      conflicts_by_id
    end

    def self.collect_batch_conflicts(candidate, others)
      conflicts = []
      others.each do |other|
        next if other[:klass].equal?(candidate[:klass])
        next if candidate[:klass].id.present? && other[:klass].id == candidate[:klass].id
        next unless other[:time_slot_present]
        next unless same_day_meta?(candidate, other)
        next unless slot_overlap_meta?(candidate, other)

        if candidate[:teacher_id].present? && candidate[:teacher_id] == other[:teacher_id]
          teacher_name = candidate[:klass].teacher&.name || other[:klass].teacher&.name
          conflicts << build_conflict(
            "teacher", candidate[:klass], other[:klass],
            object_name: teacher_name || "教师 ##{candidate[:teacher_id]}",
            detail: "教师 #{teacher_name} 在相同时段已有班级 #{other[:klass].name}"
          )
        end

        if candidate[:classroom_id].present? && candidate[:classroom_id] == other[:classroom_id]
          classroom_name = candidate[:klass].classroom&.name || other[:klass].classroom&.name
          conflicts << build_conflict(
            "classroom", candidate[:klass], other[:klass],
            object_name: classroom_name || "教室 ##{candidate[:classroom_id]}",
            detail: "教室 #{classroom_name} 在相同时段已被班级 #{other[:klass].name} 占用"
          )
        end
      end
      conflicts
    end
    private_class_method :collect_batch_conflicts

    def self.same_day_meta?(entry_a, entry_b)
      return true if entry_a[:daily] || entry_b[:daily]
      return true if entry_a[:day_type].blank? || entry_b[:day_type].blank?

      entry_a[:day_type] == entry_b[:day_type]
    end
    private_class_method :same_day_meta?

    def self.slot_overlap_meta?(entry_a, entry_b)
      entry_a[:slot_start] < entry_b[:slot_end] && entry_b[:slot_start] < entry_a[:slot_end]
    end
    private_class_method :slot_overlap_meta?

    # 对已有班级按 id 建索引，批量检查时复用
    def self.index_by_id(klasses)
      Array(klasses).each_with_object({}) { |klass, memo| memo[klass.id] = klass }
    end

    def self.same_semester_scope?(candidate, other)
      candidate.campuse_id == other.campuse_id &&
        candidate.semester_id == other.semester_id &&
        candidate.phase == other.phase
    end

    def self.class_conflict?(conflict)
      conflict.teacher? || conflict.classroom?
    end

    def self.build_conflict(type, candidate, other, object_name:, detail:)
      Conflict.new(
        type: type,
        object_name: object_name,
        klass_id: other.id,
        klass_name: other.name,
        candidate_klass_id: candidate.id,
        candidate_klass_name: candidate.name,
        candidate_phase: candidate.phase,
        detail: detail
      )
    end
    private_class_method :build_conflict
  end
end
