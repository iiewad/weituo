class Admin::SemesterSetupController < AdminController
  before_action -> { require_capability!(:manage_semesters) }
  before_action -> { require_capability!(:manage_grade_subjects) }
  before_action :prepare_step, only: :show
  before_action :resolve_target_semester, only: :sync

  STEPS = %w[semester grade_subjects times].freeze

  def show; end

  def create_semester
    semester = Current.campuse.semesters.new(semester_params)
    # 阶段 2：新建学期不抢占当前标记（首个学期由模型回调自动成为当前）；切换只走「切换到下学期」
    semester.current = false if Semester.effective_current(Current.campuse.id)

    if semester.save
      redirect_to admin_semester_setup_path(step: "grade_subjects", semester_id: semester.id),
                  notice: "学期已添加，接下来开设年级科目"
    else
      redirect_to admin_semester_setup_path(step: "semester"),
                  alert: "学期添加失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  def sync
    unless SemesterWritePolicy.preparable?(@semester)
      redirect_to admin_semester_setup_path(step: "semester"),
        alert: SemesterWritePolicy.message_for(@semester, requirement: :preparation)
      return
    end

    result = GradeSubject.sync_selection!(
      campuse: Current.campuse, semester: @semester,
      combinations: params[:combinations], times: params[:times]&.to_unsafe_h
    )

    message = "已更新 #{result[:added] + result[:removed]} 个年级科目组合"
    message += "，#{result[:blocked].size} 个组合已有班级，未取消" if result[:blocked].any?
    message += "，课次已保存" if params[:step] == "times"

    redirect_to admin_semester_setup_path(step: "times", semester_id: @semester.id, done: params[:step] == "times" ? 1 : nil),
                notice: message
  end

  private
    def prepare_step
      @step = active_step
      if @step == "semester"
        @new_semester = Semester.new(
          campuse: Current.campuse,
          seq: Current.campuse.semesters.maximum(:seq).to_i + 1,
          current: Semester.effective_current(Current.campuse.id).nil?
        )
        return
      end

      @semester = Current.campuse.semesters.find_by(id: params[:semester_id])
      if @semester.nil?
        redirect_to admin_semester_setup_path, alert: "请先创建学期或选择本校区的学期"
        return
      end
      unless SemesterWritePolicy.preparable?(@semester)
        redirect_to admin_semester_setup_path(step: "semester"),
          alert: SemesterWritePolicy.message_for(@semester, requirement: :preparation)
        return
      end

      load_configuration
    end

    def resolve_target_semester
      @semester = Current.campuse.semesters.find_by(id: params[:semester_id])
      return if @semester

      redirect_to admin_semester_setup_path(step: "semester"), alert: "学期不存在或不属于当前校区"
    end

    def active_step
      step = params[:step].to_s
      STEPS.include?(step) ? step : "semester"
    end

    def load_configuration
      @grades = Current.campuse.grades.order(:level).to_a
      @subjects = Current.campuse.subjects.ordered.to_a
      @grade_subjects = Current.campuse.grade_subjects.where(semester_id: @semester.id)
      @enabled = @grade_subjects.pluck(:grade_id, :subject_id)
      @times_by_combination = @grade_subjects.pluck(:grade_id, :subject_id, :times)
        .to_h { |grade_id, subject_id, times| [ "#{grade_id}-#{subject_id}", times ] }
      @class_counts = SemesterKlass.where(semester_id: @semester.id).group(:grade_id, :subject_id).count
    end

    def semester_params
      params.require(:semester).permit(:name, :seq, :current, :calendar_type)
    end
end
