class Admin::ExamsController < AdminController
  before_action -> { require_capability!(:view_exam_scores, message: "无权限访问该页面") }, only: :index
  before_action -> { require_capability!(:manage_exams, message: "只有超级管理员可以管理考试") },
    only: %i[create update destroy activate update_pin]

  def index
    @exams = Current.campuse.exams.includes(:semester).recent
    @current_exam = Exam.current(Current.campuse.id)
    @record_counts = ExamRecord.where(exam_id: @exams.select(:id)).group(:exam_id).count
    @cohort_count = @current_exam&.cohort&.count
    @progress_rates = progress_rates
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @new_exam = Exam.new(semester: Current.semester, current: true)
  end

  def create
    exam = Current.campuse.exams.new(exam_params.merge(created_by: Current.user))

    if exam.save
      redirect_to admin_exams_path, notice: "考试已创建"
    else
      redirect_to admin_exams_path, alert: "考试创建失败，#{exam.errors.full_messages.join("；")}"
    end
  end

  def update
    exam = Current.campuse.exams.find(params[:id])
    attrs = { name: exam_params[:name] }
    # 已有成绩后不允许再换学期，避免历史成绩归属被改掉
    if exam_params[:semester_id].present? && exam.exam_records.none?
      attrs[:semester_id] = exam_params[:semester_id]
    end

    if exam.update(attrs)
      redirect_to admin_exams_path, notice: "考试已更新"
    else
      redirect_to admin_exams_path, alert: "考试更新失败，#{exam.errors.full_messages.join("；")}"
    end
  end

  def destroy
    exam = Current.campuse.exams.find(params[:id])
    exam.destroy
    redirect_to admin_exams_path, notice: "考试「#{exam.name}」已删除"
  end

  def activate
    exam = Current.campuse.exams.find(params[:id])
    exam.activate!
    redirect_to admin_exams_path, notice: "已设为当前考试：#{exam.name}"
  end

  # 口令是校区级设置：改口令或清空后，已打开的平板会自动回到口令页
  def update_pin
    pin = params[:score_entry_pin].to_s.strip

    if Current.campuse.update(score_entry_pin: pin.presence)
      redirect_to admin_exams_path,
        notice: pin.present? ? "收集口令已更新，已打开的平板需要重新输入" : "收集口令已清空，成绩收集已关闭"
    else
      redirect_to admin_exams_path, alert: "口令保存失败，#{Current.campuse.errors.full_messages.join("；")}"
    end
  end

  private
    # 列表页按角色展示：年级主任按授权年级算比例，其他角色按全校口径（与人数一致）
    def progress_rates
      @exams.to_h do |exam|
        cohort = exam.cohort
        cohort = cohort.where(grade_id: allowed_grade_ids) if grade_director?
        total = cohort.count
        done = exam.exam_records.where(student_id: cohort.select(:id)).count
        [ exam.id, total.zero? ? 0 : (done * 100.0 / total).round(1) ]
      end
    end

    def exam_params
      params.require(:exam).permit(:name, :semester_id, :current)
    end
end
