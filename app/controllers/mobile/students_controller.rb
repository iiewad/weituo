class Mobile::StudentsController < MobileController
  include StudentScope

  PER_PAGE = 20
  FILTERS = %w[in_class out_class not_in_class].freeze

  def index
    @q = Student.ransack(params[:q])
    @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
    @filter = params[:filter].to_s.presence_in(FILTERS)

    scope = @q.result.where(campuse_id: Current.campuse.id, grade_id: @grades.ids).active
    scope = apply_filter(scope, @filter) if @filter

    @students = scope
      .includes(:grade, :day_school)
      .order(:name, :name_seq, :id)
      .page(params[:page]).per(PER_PAGE)
  end

  def show
    @student = mobile_student_scope.find(params[:id])
    @guardians = @student.guardians.order(:id)
    @klass_students = @student.klass_students
      .includes(semester_klass: [ :semester, :grade, :subject, :teacher ])
      .to_a
      .sort_by { |klass_student| [ klass_student.semester_klass.semester.seq, klass_student.semester_klass_id ] }
      .reverse
  end

  def edit
    @student = mobile_student_scope.find(params[:id])
    set_form_options
  end

  def update
    unless student_scope_valid?
      redirect_to edit_mobile_student_path(params[:id]), alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student = mobile_student_scope.find(params[:id])
    if @student.update(student_params)
      redirect_to mobile_student_path(@student), notice: "学员信息已更新"
    else
      set_form_options
      render :edit, status: :unprocessable_entity
    end
  end

  private
    # 手机端按「当前校区 + 授权年级」取学员，越权直接 404（比桌面只校验校区更严格）
    def mobile_student_scope
      Student.active.where(campuse_id: Current.campuse.id, grade_id: allowed_grade_ids)
    end

    def set_form_options
      @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
      @day_schools = Current.campuse.day_schools.order(:name)
      @semesters = Current.campuse.semesters.order(seq: :desc)
    end
end
