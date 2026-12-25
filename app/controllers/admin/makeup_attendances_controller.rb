class Admin::MakeupAttendancesController < AdminController
  before_action -> { require_capability!(:manage_klasses, message: "无权限访问该页面") }

  def create
    @sk = find_correction_klass!(params[:semester_klass_id])
    course = @sk.courses.find(params[:course_id])
    student = Student.active.where(campuse_id: @sk.campuse_id).find(params[:student_id])
    record = MakeupAttendance.new(
      semester_klass: @sk, course: course, student: student, created_by: Current.user,
      makeup_at: TimeSlot.makeup_at(params[:makeup_date], params[:time_slot_id], campuse_id: @sk.campuse_id),
      remark: params[:remark].to_s.strip.presence
    )

    if record.save
      log_corrected_write(@sk.semester, "补课登记", record, course_id: course.id, student_id: student.id)
      redirect_to admin_semester_klass_path(@sk),
        notice: "已登记 #{student.identity_label} 第 #{course.seq} 课补课"
    else
      redirect_to admin_semester_klass_path(@sk),
        alert: "补课登记失败：#{record.errors.full_messages.join("；")}"
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to admin_semester_klass_path(@sk), alert: "该学员本课次已登记补课"
  end

  def destroy
    @sk = find_correction_klass!(params[:semester_klass_id])
    record = MakeupAttendance.where(semester_klass_id: @sk.id).find(params[:id])
    record.destroy!
    log_corrected_write(@sk.semester, "补课取消", record, student_id: record.student_id)
    redirect_back_or_to admin_semester_klass_path(@sk), notice: "已取消补课记录"
  end
end
