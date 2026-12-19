class Admin::KlassStudentsController < AdminController
  include KlassTransferTargets

  # 普通移出只做归档；硬删除仅超级管理员可用的数据修正入口
  def destroy
    @sk = find_roster_editable_klass!(params[:semester_klass_id])
    return if removal_blocked?
    @klass_student = @sk.klass_students.find(params[:id])
    @klass_student.archive!
    log_corrected_write(@sk.semester, "名单移出", @klass_student)
    redirect_to admin_semester_klass_path(@sk), notice: "已移出班级，历史考勤已保留"
  end

  # 考勤表勾选后批量移出，历史考勤保留
  def remove_batch
    @sk = find_roster_editable_klass!(params[:semester_klass_id])
    return if removal_blocked?
    klass_students = @sk.klass_students.where(id: params[:ids]).to_a
    if klass_students.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要移出的学员"
      return
    end

    klass_students.each(&:archive!)
    log_corrected_write(@sk.semester, "名单批量移出", nil,
      objects: klass_students.map { |ks| "学员##{ks.student_id}" })
    redirect_to admin_semester_klass_path(@sk), notice: "已移出 #{klass_students.size} 名学员，历史考勤已保留"
  end

  # 硬删除：连同考勤彻底删除报名记录（含已移出 / 已转出），不可恢复。
  # 仅超级管理员可执行；管理员 / 经理与年级主任均无此权限
  def purge_batch
    @sk = find_operational_klass!(params[:semester_klass_id])
    unless access.admin?
      redirect_to admin_semester_klass_path(@sk), alert: "只有超级管理员可以硬删除班级学员"
      return
    end

    klass_students = @sk.all_klass_students.where(id: params[:ids]).to_a
    if klass_students.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要硬删除的学员"
      return
    end

    klass_students.each(&:destroy!)
    redirect_to admin_semester_klass_path(@sk),
      notice: "已硬删除 #{klass_students.size} 名学员的报名与考勤记录"
  end

  # 考勤表勾选后批量退课：从所选课次起级联，报名转 out
  def quit_batch
    @sk = find_correction_klass!(params[:semester_klass_id])
    klass_students = @sk.klass_students.where(id: params[:ids]).to_a
    if klass_students.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要退课的学员"
      return
    end

    course = @sk.courses.find_by(id: params[:course_id])
    unless course&.started?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择已开课的课次"
      return
    end

    valid = klass_students.select { |ks| ks.in? && course.attendances.find_by(klass_student_id: ks.id)&.may_mark_quit? }
    Attendance.transaction do
      valid.each do |ks|
        attendance = course.attendances.find_by!(klass_student_id: ks.id)
        attendance.mark_quit!
        attendance.update!(marked_by: Current.user)
      end
    end

    if valid.any?
      log_corrected_write(@sk.semester, "批量退课", nil,
        objects: valid.map { |ks| "学员##{ks.student_id}" }, course_id: course.id)
    end
    skipped = klass_students.size - valid.size
    notice = "已退课 #{valid.size} 名学员"
    notice += "，跳过 #{skipped} 名状态不符的学员" if skipped.positive?
    redirect_to admin_semester_klass_path(@sk), notice: notice
  end

  # 考勤表勾选后批量转出：所选课次决定目标班入班课次，一并加入目标班
  def transfer_batch
    @sk = find_correction_klass!(params[:semester_klass_id])
    course = @sk.courses.find_by(id: params[:course_id])
    unless course&.started?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择已开课的课次"
      return
    end

    target = transfer_target_klasses_for(@sk).find_by(id: params[:target_semester_klass_id])
    if target.blank?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要转入的班级"
      return
    end
    if KlassTransfer.join_course_seq_for(course: course, target: target).nil?
      redirect_to admin_semester_klass_path(@sk), alert: "#{target.name} 没有课次，无法转入"
      return
    end

    klass_students = @sk.klass_students.where(id: params[:ids]).to_a
    if klass_students.empty?
      redirect_to admin_semester_klass_path(@sk), alert: "请选择要转出的学员"
      return
    end

    valid = klass_students.select do |ks|
      enrollment = KlassStudent.active.find_by(semester_klass_id: target.id, student_id: ks.student_id)
      (enrollment.blank? || enrollment.transfer?) &&
        course.attendances.find_by(klass_student_id: ks.id)&.may_mark_transfer?
    end
    skipped = klass_students.size - valid.size
    conflict_labels = []
    valid = valid.reject do |ks|
      conflict_names = ScheduleConflict.conflicting_klass_names(ks.student, target, exclude_klass_ids: [ @sk.id ])
      next false if conflict_names.empty?

      conflict_labels << "#{ks.student.identity_label}（#{conflict_names.join("、")}）"
      true
    end
    Attendance.transaction do
      valid.each do |ks|
        KlassTransfer.new(
          source_sk: @sk,
          attendance: course.attendances.find_by!(klass_student_id: ks.id),
          target: target,
          actor: Current.user
        ).call
      end
    end

    if valid.any?
      log_corrected_write(@sk.semester, "批量转出", nil,
        objects: valid.map { |ks| "学员##{ks.student_id}" }, target_klass_id: target.id)
    end
    notice = "已将 #{valid.size} 名学员转出到 #{target.name}"
    notice += "，跳过 #{skipped} 名状态不符的学员" if skipped.positive?
    notice += "，#{conflict_labels.size} 名因时段冲突未转出：#{conflict_labels.join("、")}" if conflict_labels.any?
    redirect_to admin_semester_klass_path(@sk), notice: notice
  end

  def restore
    @sk = find_roster_editable_klass!(params[:semester_klass_id])
    @klass_student = @sk.all_klass_students.find(params[:id])
    @klass_student.restore!
    log_corrected_write(@sk.semester, "名单恢复", @klass_student)
    redirect_to admin_semester_klass_path(@sk), notice: "已恢复到班级"
  end

  # 撤销退课，恢复为在班；转出不可撤销，需在转入的班级反向转出回来
  def reinstate
    @sk = find_correction_klass!(params[:semester_klass_id])
    @klass_student = @sk.klass_students.find(params[:id])
    if @klass_student.transfer?
      redirect_to admin_semester_klass_path(@sk), alert: "已转出，请在转入的班级中再转出回本班"
      return
    end

    @klass_student.reinstate!
    log_corrected_write(@sk.semester, "撤销退课", @klass_student)
    redirect_to admin_semester_klass_path(@sk),
      notice: "已撤销 #{@klass_student.student.identity_label} 的退课"
  end

  private

  # 已开课的班级名单以考勤为准：移出会让已有考勤失去报名依据，调整名单只能走退课 / 转出；
  # 阶段4：历史学期临时解锁的名单更正本就针对已开课班，不受此限
  def removal_blocked?
    return false unless @sk.courses.where.not(start_date: nil).exists?
    return false if SemesterWritePolicy.correctable?(@sk.semester) && SemesterWritePolicy.historical?(@sk.semester)

    redirect_to admin_semester_klass_path(@sk), alert: "本班已有开课记录，不能移出学员，请改用「退课」或「转出」"
    true
  end
end
