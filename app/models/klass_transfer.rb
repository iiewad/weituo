# 单个学员的真实转班：标记源班考勤转出、写入目标班报名与入班课次。
# 单学员转出与勾选批量转出共用；调用方负责外层事务。
class KlassTransfer
  def self.join_course_seq_for(course:, target:)
    last_seq = target.courses.maximum(:seq)
    return nil if last_seq.nil?

    first_unstarted = target.courses.where(start_date: nil).minimum(:seq)
    aligned = course.seq + 1
    return aligned if target.courses.exists?(seq: aligned) && (first_unstarted.nil? || aligned >= first_unstarted)

    first_unstarted || last_seq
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
    @attendance.mark_transfer!
    # 发起转出的那一行如果是真实考勤，恢复原状态；转出点通过 transfer_target_klass_id 保留，
    # 原班级历史考勤不被「转」覆盖。转入前的「入」行没有真实考勤，仍保留 transfer。
    previous = @attendance.reload.status_before_transfer
    restorable = previous.present? && Attendance::RESTORABLE_BEFORE_TRANSFER.include?(previous)
    @attendance.update!(
      marked_by: @actor,
      transfer_target_klass_id: @target.id,
      status: restorable ? previous : @attendance.status,
      status_before_transfer: restorable ? nil : @attendance.status_before_transfer
    )
    student.join_klass(@target, course_seq: entry_seq, mark_previous_absent: false, reinstate: true, transfer_from: @source_sk)
    student.mark_transferred_in_attendances(@target, before_seq: entry_seq)
    student
  end
end
