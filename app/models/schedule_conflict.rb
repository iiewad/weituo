# 学员在同学期同阶段班级之间的上课时段冲突判断。
# 口径：两个班默认时段有交集，且可能同一天上课：
# - 周末学期绑定不同上课日（周六班 / 周日班）不算冲突；上课日未指定时按可能同一天保守处理
# - 按天学期不分上课日，所有班级共用同一日期表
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
    ).where.not(id: exclude_ids).includes(:semester, :time_slot)

    other_klasses.select { |other| between?(klass, other) }
  end

  def self.conflicting_klass_names(student, klass, exclude_klass_ids: [])
    conflicting_klasses(student, klass, exclude_klass_ids:).map(&:name).uniq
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

  private_class_method :same_day_possible?, :slot_overlap?
end
