class Admin::ExamsController < AdminController
  before_action -> { require_capability!(:view_exam_scores, message: "无权限访问该页面") }, only: :index
  # 口令是校区级设置，仍只有超级管理员能改
  before_action -> { require_capability!(:manage_exams, message: "只有超级管理员可以管理考试") }, only: :update_pin
  before_action :require_exam_creator, only: :create
  before_action :load_managed_exam, only: %i[update destroy activate]

  def index
    @exams = Current.campuse.exams.includes(:semester, :exam_grade_currents).recent.to_a
    @current_exams = Exam.current_exams(Current.campuse.id).includes(:semester).to_a
    if grade_director?
      # 年级主任只看覆盖自己授权年级的考试；点进去也只会出现自己年级的学员
      @exams.select! { |exam| (exam.covered_grade_ids & access.allowed_grade_ids).any? }
      @current_exams.select! { |exam| (exam.covered_grade_ids & access.allowed_grade_ids).any? }
    end
    @current_cohort_counts = @current_exams.index_with { |exam| exam.cohort.count }
    @record_counts = ExamRecord.where(exam_id: @exams.map(&:id)).group(:exam_id).count
    @progress_rates = progress_rates
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @new_exam = Exam.new(semester: Current.semester)
  end

  def create
    exam = Current.campuse.exams.new(exam_params.merge(created_by: Current.user))
    exam.grade_ids = create_grade_scope_ids

    if exam.save
      exam.activate! if params.dig(:exam, :current).to_s == "1"
      redirect_to admin_exams_path, notice: "考试已创建"
    else
      redirect_to admin_exams_path, alert: "考试创建失败，#{exam.errors.full_messages.join("；")}"
    end
  end

  def update
    attrs = { name: exam_params[:name] }
    # 已有成绩后不允许再换学期，避免历史成绩归属被改掉
    if exam_params[:semester_id].present? && @exam.exam_records.none?
      attrs[:semester_id] = exam_params[:semester_id]
    end

    if @exam.update(attrs)
      redirect_to admin_exams_path, notice: "考试已更新"
    else
      redirect_to admin_exams_path, alert: "考试更新失败，#{@exam.errors.full_messages.join("；")}"
    end
  end

  def destroy
    @exam.destroy
    redirect_to admin_exams_path, notice: "考试「#{@exam.name}」已删除"
  end

  def activate
    @exam.activate!
    grades = @exam.covered_grade_names.join("、")
    redirect_to admin_exams_path, notice: "已设为当前考试：#{@exam.name}#{grades.present? ? "（#{grades}）" : ""}"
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
    def require_exam_creator
      return if access.can_create_exams?

      redirect_to admin_exams_path, alert: "无权限新建考试"
    end

    def load_managed_exam
      @exam = Current.campuse.exams.find(params[:id])
      return if access.can_manage_exam?(@exam)

      redirect_to admin_exams_path, alert: "无权限管理该考试"
    end

    # 管理员新建的考试覆盖全部年级；年级主任只覆盖自己的授权年级
    def create_grade_scope_ids
      grade_director? ? allowed_grade_ids : Current.campuse.grades.ids
    end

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
      params.require(:exam).permit(:name, :semester_id)
    end
end
