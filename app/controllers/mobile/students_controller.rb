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
    @managers = GradeDirectorAssignment.for_students(
      @students.map(&:id), campuse: Current.campuse, semester: Current.semester
    )
  end

  def new
    @student = Student.new(
      campuse: Current.campuse,
      grade_id: Current.user.grades_by_campuse(Current.campuse.id).order(:level).first&.id,
      in_semester: Current.semester
    )
    set_form_options
  end

  def create
    unless student_scope_valid?
      redirect_to new_mobile_student_path, alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student = Student.new(student_params)
    @student.campuse_id = Current.campuse.id
    @student.created_by = Current.user
    @student.require_guardian = true

    if @student.save
      ahoy.track "新建学员", grade_id: @student.grade_id, channel: analytics_channel
      redirect_to mobile_student_path(@student), notice: "学员创建成功"
    else
      set_form_options
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @student = mobile_student_scope.find(params[:id])
    @manager = GradeDirectorAssignment.for_students(
      [ @student.id ], campuse: Current.campuse, semester: Current.semester
    )[@student.id]
    @guardians = @student.guardians.order(:id)
    @klass_students = @student.klass_students
      .includes(semester_klass: [ :semester, :grade, :subject, :teacher ])
      .to_a
      .sort_by { |klass_student| [ klass_student.semester_klass.semester.seq, klass_student.semester_klass_id ] }
      .reverse
    @exclusions = StudentExclusion
      .where(campuse_id: Current.campuse.id, student_id: @student.id)
      .joins(:semester)
      .includes(:semester, :requested_by, :reviewed_by, :revoked_by, :rich_text_reason)
      .order("semesters.seq DESC, student_exclusions.created_at DESC, student_exclusions.id DESC")
    @communication_notes = @student.communication_notes.home_school.recent
      .includes(:author, :guardian, exam_record: :exam).first(5)
    @exam_records = exam_records_for(@student)
    @note = CommunicationNote.new(student: @student, happened_at: CommunicationNote.default_happened_at)
  end

  def edit
    @student = mobile_student_scope.find(params[:id])
    set_form_options
  end

  def update
    @student = mobile_student_scope.find(params[:id])
    unless student_scope_valid?(current_in_semester_id: @student.in_semester_id)
      redirect_to edit_mobile_student_path(params[:id]), alert: "年级、日校或入学学期不在当前授权范围内"
      return
    end

    @student.require_guardian = true
    if @student.update(student_params)
      redirect_to mobile_student_path(@student), notice: "学员信息已更新"
    else
      set_form_options
      render :edit, status: :unprocessable_entity
    end
  end

  # 手机端快速补录沟通记录：来自学员详情页的内联表单
  def notes
    @student = mobile_student_scope.find(params[:id])
    @note = CommunicationNote.new(note_params)
    @note.student = @student
    @note.campuse = Current.campuse
    @note.semester = Current.semester
    @note.author = Current.user

    if @note.save
      redirect_to mobile_student_path(@student), notice: "已添加沟通记录"
    else
      redirect_to mobile_student_path(@student), alert: "保存失败，#{@note.errors.full_messages.join("；")}"
    end
  end

  private
    # 手机端按「当前校区 + 授权年级」取学员，越权直接 404（比桌面只校验校区更严格）
    def mobile_student_scope
      Student.active.where(campuse_id: Current.campuse.id, grade_id: allowed_grade_ids)
    end

    def note_params
      params.require(:communication_note).permit(
        :guardian_id, :happened_at, :channel, :student_issue, :parent_feedback, :school_plan, :score,
        :exam_record_id
      )
    end

    def exam_records_for(student)
      student.exam_records.includes(exam: :semester).joins(:exam)
        .order("exams.created_at DESC, exam_records.id DESC")
    end

    def set_form_options
      @grades = Current.user.grades_by_campuse(Current.campuse.id).order(:level)
      @day_schools = Current.campuse.day_schools.order(:name)
      @semesters = Current.campuse.semesters.order(seq: :desc)
    end
end
