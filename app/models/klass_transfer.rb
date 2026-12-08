# 单个学员的真实转班：标记源班考勤转出、写入目标班报名与入班课次。
# 单学员转出与勾选批量转出共用；调用方负责外层事务。
class KlassTransfer
  # 入班课次与源班转出课次同序号对齐：源班第 4 课转出（该课记为「转出」），
  # 目标班也从第 4 课起上课，第 4 课之前的目标班课次才是「转入」。
  # 目标班课次少于源班时落到目标班最后一课。
  def self.join_course_seq_for(course:, target:)
    last_seq = target.courses.maximum(:seq)
    return nil if last_seq.nil?

    [ course.seq, last_seq ].min
  end

  def initialize(source_sk:, attendance:, target:, actor:)
    @source_sk = source_sk
    @attendance = attendance
    @target = target
    @actor = actor
  end

  # 目标班没有课次时返回 nil，不写任何数据
  def call
    entry_seq = self.class.join_course_seq_for(course: @attendance.course, target: @target)
    return nil if entry_seq.nil?

    student = @attendance.klass_student.student
    # 源班转出课次保持「转出」；被覆盖的真实考勤留在 status_before_transfer，
    # 反向转回原班时由 mark_transferred_in_attendances 恢复。
    @attendance.mark_transfer!
    @attendance.update!(marked_by: @actor, transfer_target_klass_id: @target.id)
    student.join_klass(@target, course_seq: entry_seq, mark_previous_absent: false, reinstate: true, transfer_from: @source_sk)
    student.mark_transferred_in_attendances(@target, before_seq: entry_seq)
    student
  end
end
