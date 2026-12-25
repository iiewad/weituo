class Admin::AttendancesController < AdminController
  include KlassDetailContext
  include KlassTransferTargets

  # 可直接从考勤格切换的状态；转出必须走 #transfer 并选择目标班级。
  # 转入 / 转出考勤行由真实转班生成，这里不允许直接改写。
  MARKABLE_STATUSES = %w[normal absent personal_leave sick_leave filled quit].freeze
  # 只改当前考勤行的状态走行级流式替换；退课会级联报名与花名册，仍整体刷新
  STREAMABLE_STATUSES = (MARKABLE_STATUSES - %w[quit]).freeze
  STATUS_LABELS = Attendance::STATUS_META.transform_values { |meta| meta[:name] }.freeze

  def mark
    @sk = find_correction_klass!(params[:semester_klass_id])
    @course = @sk.courses.find(params[:course_id])
    @attendance = @course.attendances
      .includes(:course, :marked_by, klass_student: [ :student, :transfer_source_klass ])
      .find(params[:id])
    status = params[:status].to_s

    student_id = @attendance.klass_student&.student_id
    if student_id && MakeupAttendance.exists?(source_course_id: @course.id, student_id: student_id)
      redirect_to attendance_page_path, alert: "该课次已在外班补课，考勤不可修改"
      return
    end

    unless MARKABLE_STATUSES.include?(status)
      message = status == "transfer" ? "转出请在转出抽屉中选择目标班级" : "未知的考勤状态"
      redirect_to attendance_page_path, alert: message
      return
    end

    unless @course.started?
      redirect_to attendance_page_path, alert: "该课次尚未开课，无法修改考勤"
      return
    end

    # 已补的考勤允许直接修改补课日期时间与备注，不再走 mark_filled 状态迁移
    editing_filled = status == "filled" && @attendance.filled?

    # 状态迁移级联本就在 AASM 事务内；这里把操作人记录也纳入同一事务
    begin
      Attendance.transaction do
        @attendance.public_send("mark_#{status}!") unless editing_filled
        @attendance.update!(marked_by: Current.user, **makeup_attributes_for(status))
      end
    rescue AASM::InvalidTransition
      redirect_to attendance_page_path,
        alert: "当前考勤状态无法改为「#{STATUS_LABELS.fetch(status, status)}」"
      return
    rescue ActiveRecord::RecordInvalid => e
      redirect_to attendance_page_path,
        alert: "考勤更新失败：#{e.record.errors.full_messages.join("；")}"
      return
    rescue ActiveRecord::RecordNotFound
      redirect_to attendance_page_path,
        alert: "学员报名记录已变更，请刷新后重试"
      return
    end
    log_corrected_write(@sk.semester, editing_filled ? "补课信息修改" : "考勤状态修改", @attendance, course_id: @course.id)

    ahoy.track "点名考勤", klass_id: @sk.id, course_id: @course.id, status: status, channel: analytics_channel

    respond_to do |format|
      format.html { redirect_to attendance_page_path, notice: "考勤已更新" }

      format.turbo_stream do
        if STREAMABLE_STATUSES.include?(status) && attendance_cell_partial
          # 桌面端只替换当前格子，按单个学员加载转出上下文，避免重算整张考勤矩阵
          set_transfer_context(student_ids: [ @attendance.klass_student.student_id ])
          set_makeup_source_context
          render turbo_stream: [
            turbo_stream.replace(
              "attendance_cell_#{@attendance.klass_student_id}_#{@course.id}",
              partial: attendance_cell_partial,
              locals: {
                student: @attendance.klass_student.student,
                course: @course,
                semester_klass_student: @attendance.klass_student,
                attendance: @attendance
              }
            ),
            turbo_stream.update("flash", partial: attendance_flash_partial)
          ]
        elsif STREAMABLE_STATUSES.include?(status)
          set_klass_row_context
          ks = @klass_students.find { |klass_student| klass_student.id == @attendance.klass_student_id }
          if ks
            render turbo_stream: [
              turbo_stream.replace(ks, partial: attendance_row_partial, locals: { ks: ks }),
              turbo_stream.update("flash", partial: attendance_flash_partial)
            ]
          else
            redirect_to attendance_page_path, notice: "考勤已更新"
          end
        else
          redirect_to attendance_page_path, notice: "考勤已更新"
        end
      end
    end
  end

  # 考勤格浮层：点击格子时按需返回该格的操作卡，整张考勤表只保留一个卡片容器。
  def card
    @sk = campuse_klasses.find(params[:semester_klass_id])
    @time_slots = @sk.campuse.time_slots.order(:start_time, :end_time).to_a
    @course = @sk.courses.find(params[:course_id])
    @attendance = @course.attendances
      .includes(:marked_by, klass_student: [ :student, :transfer_source_klass ])
      .find(params[:id])
    @semester_klass_student = @attendance.klass_student
    @student = @semester_klass_student.student
    @makeup_records = MakeupAttendance
      .where(source_course_id: @course.id, student_id: @student.id)
      .includes(:semester_klass, :course)
      .order(:id)
      .to_a

    render partial: "admin/semester_klasses/attendance_card", layout: false
  end

  # 转出引导：把学员转出当前班的同时加入目标班，保留原班考勤历史。
  def transfer
    @sk = find_correction_klass!(params[:semester_klass_id])
    @course = @sk.courses.find(params[:course_id])
    @attendance = @course.attendances.find(params[:id])
    @student = @attendance.klass_student.student

    unless @course.started?
      redirect_to attendance_page_path, alert: "该课次尚未开课，无法转出"
      return
    end

    target = transfer_target_klasses_for(@sk).find_by(id: params[:target_semester_klass_id])

    if target.blank?
      redirect_to attendance_page_path, alert: "请选择要转入的班级"
      return
    end
    # 报名为 transfer 的目标班允许转入：学员已在原班转出，反向转出即可回班
    existing_enrollment = KlassStudent.active.find_by(semester_klass_id: target.id, student_id: @student.id)
    if existing_enrollment&.in?
      redirect_to attendance_page_path, alert: "#{@student.identity_label} 已在 #{target.name} 中"
      return
    end
    if existing_enrollment&.out?
      redirect_to attendance_page_path,
        alert: "#{@student.identity_label} 曾在 #{target.name} 退课，请到该班底部点「撤销」恢复在班"
      return
    end
    unless @attendance.may_mark_transfer?
      redirect_to attendance_page_path, alert: "当前考勤状态无法转出"
      return
    end

    if KlassTransfer.join_course_seq_for(course: @course, target: target).nil?
      redirect_to attendance_page_path, alert: "#{target.name} 没有课次，无法转入"
      return
    end

    conflict_names = ScheduleConflict.conflicting_klass_names(@student, target, exclude_klass_ids: [ @sk.id ])
    if conflict_names.any?
      redirect_to attendance_page_path,
        alert: "#{@student.identity_label} 与 #{conflict_names.join("、")} 的上课时段冲突，无法转入"
      return
    end

    Attendance.transaction do
      KlassTransfer.new(
        source_sk: @sk, attendance: @attendance, target: target, actor: Current.user
      ).call
    end
    log_corrected_write(@sk.semester, "考勤转出", @attendance, target_klass_id: target.id)

    redirect_to attendance_page_path,
      notice: "已将 #{@student.identity_label} 转出到 #{target.name}"
  end

  private
    # 补课销假的登记信息只挂在当前考勤记录上；改成其它状态时清掉，避免残留旧补课信息
    def makeup_attributes_for(status)
      if status == "filled"
        {
          makeup_at: TimeSlot.makeup_at(params[:makeup_date], params[:time_slot_id], campuse_id: @sk.campuse_id),
          remark: params[:remark].to_s.strip.presence
        }
      else
        { makeup_at: nil, remark: nil }
      end
    end

    # 操作后的回跳页、行 partial 与提示 partial；手机端 /m 子类覆盖成手机页面
    def attendance_page_path
      admin_semester_klass_path(@sk)
    end

    def attendance_row_partial
      "admin/semester_klasses/attendance_row"
    end

    # 桌面端按格替换；手机端一行就是一个课次，仍走整行替换
    def attendance_cell_partial
      "admin/semester_klasses/attendance_cell"
    end

    def attendance_flash_partial
      "admin/shared/alert"
    end
end
