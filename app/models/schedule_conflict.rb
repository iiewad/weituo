# 学员在同学期同阶段班级之间的上课时段冲突判断。
# 口径：两个班默认时段有交集，且可能同一天上课：
# - 周末学期绑定不同上课日（周六班 / 周日班）不算冲突；上课日未指定时按可能同一天保守处理
# - 暑寒（按天）学期不分上课日，同学期同阶段班级共用同一期段的日期列
# - 时段未设置、退课 / 转出 / 已归档的报名、不同学期或阶段都不参与比较
class ScheduleConflict
  # 学员当前在班的其它班级中，与目标班时段冲突的班级
  def self.conflicting_klasses(student, klass, exclude_klass_ids: [])
    return [] if klass.time_slot_id.blank?

    exclude_ids = Array(exclude_klass_ids).map(&:to_i) | [ klass.id ]
    other_klasses = SemesterKlass.where(
      semester_id: klass.semester_id,
      phase: klass.phase,
      id: KlassStudent.active.where(student_id: student.id, status: "in").select(:semester_klass_id)
    ).where.not(id: exclude_ids).includes(:semester, :time_slot, :grade, :subject)

    other_klasses.select { |other| between?(klass, other) }
  end

  def self.conflicting_klass_names(student, klass, exclude_klass_ids: [])
    conflicting_klasses(student, klass, exclude_klass_ids:).map(&:name).uniq
  end

  # 批量统计各班在班学员中与同学期同阶段其它在班班级时段冲突的人数（学员去重）。
  # 入参为要统计的班级；对照范围取这些班级所在学期的全部班级（筛选 / 负责人子集也能撞到表外班级）。
  # 返回 { klass_id => 人数 }，只包含有冲突学员的班级。
  def self.conflicting_student_counts(klasses, all_klasses: nil)
    targets = Array(klasses).compact
    return {} if targets.empty?

    all_klasses ||= SemesterKlass.where(semester_id: targets.map(&:semester_id).uniq)
      .includes(:semester, :time_slot).to_a
    entries = all_klasses.map do |klass|
      semester = klass.semester
      slot = klass.time_slot
      {
        klass: klass, semester_id: klass.semester_id, phase: klass.phase, day_type: klass.day_type,
        daily: semester&.daily? || false, time_slot_present: slot.present?,
        slot_start: slot&.start_time, slot_end: slot&.end_time
      }
    end
    conflicting_ids_by_klass = Hash.new { |hash, klass_id| hash[klass_id] = Set.new }
    entries.group_by { |entry| [ entry[:semester_id], entry[:phase] ] }.each_value do |group|
      group.combination(2) do |entry_a, entry_b|
        next unless batch_between?(entry_a, entry_b)

        klass_a = entry_a[:klass]
        klass_b = entry_b[:klass]
        conflicting_ids_by_klass[klass_a.id] << klass_b.id
        conflicting_ids_by_klass[klass_b.id] << klass_a.id
      end
    end

    target_ids = targets.map(&:id).to_set
    memberships_by_student = Hash.new { |hash, student_id| hash[student_id] = Set.new }
    roster_by_klass = Hash.new { |hash, klass_id| hash[klass_id] = [] }
    KlassStudent.active.where(status: "in", semester_klass_id: all_klasses.map(&:id))
      .pluck(:student_id, :semester_klass_id)
      .each do |student_id, klass_id|
        memberships_by_student[student_id] << klass_id
        roster_by_klass[klass_id] << student_id if target_ids.include?(klass_id)
      end

    target_ids.each_with_object({}) do |klass_id, counts|
      conflict_ids = conflicting_ids_by_klass[klass_id]
      next if conflict_ids.empty?

      count = roster_by_klass[klass_id].count { |student_id| memberships_by_student[student_id].intersect?(conflict_ids) }
      counts[klass_id] = count if count.positive?
    end
  end

  # 单个班级在班名单中与同学期同阶段其它在班班级时段冲突的学员明细：{ student_id => [冲突班级名, ...] }
  def self.conflicting_klass_names_by_student(klass, student_ids:)
    student_ids = Array(student_ids)
    return {} if klass.time_slot_id.blank? || klass.semester_id.blank? || student_ids.empty?

    conflicting_by_id = SemesterKlass
      .where(semester_id: klass.semester_id, phase: klass.phase)
      .where.not(id: klass.id)
      .includes(:semester, :time_slot, :grade, :subject)
      .to_a
      .select { |other| between?(klass, other) }
      .index_by(&:id)
    return {} if conflicting_by_id.empty?

    KlassStudent.active
      .where(status: "in", student_id: student_ids, semester_klass_id: conflicting_by_id.keys)
      .distinct
      .pluck(:student_id, :semester_klass_id)
      .group_by(&:first)
      .transform_values { |pairs| pairs.map { |_, klass_id| conflicting_by_id.fetch(klass_id).name }.uniq }
  end

  # 两个班是否会撞在同一时间段：同学期同阶段、时段有交集、可能同一天上课
  def self.between?(klass_a, klass_b)
    return false if klass_a.semester_id != klass_b.semester_id
    return false if klass_a.phase != klass_b.phase
    return false if klass_a.time_slot_id.blank? || klass_b.time_slot_id.blank?
    return false unless same_day_possible?(klass_a, klass_b)

    slot_overlap?(klass_a.time_slot, klass_b.time_slot)
  end

  # 按天学期不分周六 / 周日；周末学期上课日不同则不会同一天。
  # 上课日未指定的班级无法排除，按可能同一天处理。
  def self.same_day_possible?(klass_a, klass_b)
    return true if klass_a.semester.daily? || klass_b.semester.daily?
    return true if klass_a.day_type.blank? || klass_b.day_type.blank?

    klass_a.day_type == klass_b.day_type
  end

  def self.slot_overlap?(slot_a, slot_b)
    slot_a.start_time < slot_b.end_time && slot_b.start_time < slot_a.end_time
  end

  def self.batch_between?(entry_a, entry_b)
    return false unless entry_a[:time_slot_present] && entry_b[:time_slot_present]
    return false unless entry_a[:daily] || entry_b[:daily] ||
      entry_a[:day_type].blank? || entry_b[:day_type].blank? ||
      entry_a[:day_type] == entry_b[:day_type]

    entry_a[:slot_start] < entry_b[:slot_end] && entry_b[:slot_start] < entry_a[:slot_end]
  end
  private_class_method :batch_between?
end
