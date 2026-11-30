class Admin::StudentExclusionsController < AdminController
  PER_PAGE = 30

  before_action -> { require_capability!(:view_student_exclusions, message: "无权限访问该页面") }
  before_action -> { require_capability!(:request_student_exclusion, message: "无权限发起排除申请") }, only: :create
  before_action -> { require_capability!(:review_student_exclusion, message: "无权限审批排除申请") }, only: %i[approve reject revoke]

  def index
    @status_param = selected_status_param
    @status = @status_param == "all" ? nil : @status_param
    @grade_id = params[:grade_id].presence
    @semester_id = params[:semester_id].presence
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @name = params[:name].to_s.strip
    @status_counts = semester_scoped_exclusions.group(:status).count
    @preselected_student_id = params[:student_id].presence
    @exclusions = filtered_scope
      .includes(:requested_by, :reviewed_by, :revoked_by, :rich_text_reason, student: :grade)
      .recent
      .page(params[:page])
      .per(PER_PAGE)
    @reviewer = reviewer?
    @can_request = access.can?(:request_student_exclusion)
    @grade_options = Current.campuse.grades.where(id: allowed_grade_ids).order(:level)
    @request_students = @can_request ? request_students : Student.none
  end

  def create
    student = access.editable_students(Student).active.find_by(id: params[:student_id])
    unless student
      redirect_to admin_student_exclusions_path, alert: "请选择可发起排除申请的学员"
      return
    end

    if grade_director? && managed_director_for(student) != Current.user
      redirect_to admin_student_exclusions_path, alert: "只能对自己管理的学员发起排除申请"
      return
    end

    attributes = {
      campuse: Current.campuse,
      semester: Current.semester,
      student: student,
      reason: params[:reason].to_s,
      requested_by: Current.user
    }
    if direct_approval?
      attributes.merge!(
        status: "approved",
        reviewed_by: Current.user,
        reviewed_at: Time.current,
        review_note: access.admin? ? "超级管理员发起，直接生效" : "管理员发起，直接生效"
      )
    end

    exclusion = StudentExclusion.new(attributes)
    if exclusion.save
      notice = direct_approval? ? "已排除 #{student.name}，立即生效" : "已提交 #{student.name} 的排除申请，等待审批"
      redirect_to admin_student_exclusions_path(status: direct_approval? ? "approved" : "pending"), notice: notice
    else
      redirect_to admin_student_exclusions_path, alert: "提交失败，#{exclusion.errors.full_messages.join("；")}"
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to admin_student_exclusions_path, alert: "该学员已有待审批或已通过的排除记录"
  end

  def approve
    exclusion = visible_exclusions.find(params[:id])
    if exclusion.approve!(reviewer: Current.user, note: params[:review_note])
      redirect_to index_back_path, notice: "已通过 #{exclusion.student.name} 的排除申请"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  def reject
    exclusion = visible_exclusions.find(params[:id])
    if exclusion.reject!(reviewer: Current.user, note: params[:review_note])
      redirect_to index_back_path, notice: "已驳回 #{exclusion.student.name} 的排除申请"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  def revoke
    exclusion = visible_exclusions.find(params[:id])
    if exclusion.revoke!(actor: Current.user, note: params[:revoke_note])
      redirect_to index_back_path, notice: "已撤销 #{exclusion.student.name} 的排除，恢复参与统计"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  private
    def selected_status_param
      value = params[:status].presence
      return value if value == "all" || StudentExclusion::STATUSES.key?(value)

      reviewer? ? "pending" : "all"
    end

    def reviewer?
      access.can?(:review_student_exclusion)
    end

    def visible_exclusions
      scope = StudentExclusion.where(
        campuse_id: Current.campuse.id,
        student_id: access.editable_students(Student).select(:id)
      )
      return scope unless grade_director?

      scope.or(
        StudentExclusion.where(campuse_id: Current.campuse.id, requested_by_id: Current.user.id)
      )
    end

    def semester_scoped_exclusions
      scope = visible_exclusions
      scope = scope.where(semester_id: @semester_id) if @semester_id.present?
      scope
    end

    def filtered_scope
      scope = semester_scoped_exclusions.joins(:student)
      scope = scope.where(status: @status) if @status.present?
      scope = scope.where(students: { grade_id: @grade_id }) if @grade_id.present?
      if @name.present?
        scope = scope.where("students.name LIKE ?", "%#{Student.sanitize_sql_like(@name)}%")
      end
      scope
    end

    # 超级管理员和管理员发起即通过；只有年级主任发起需要审批
    def direct_approval?
      access.admin? || access.manager?
    end

    def request_students
      students = direct_approval? ? access.editable_students(Student).active : managed_students
      students.where.not(id: StudentExclusion.active.where(semester_id: Current.semester.id).select(:student_id))
        .includes(:grade)
        .order(:name)
    end

    # 年级主任只能对自己当前学期「管理人」为本人、且在授权年级内的学员发起
    def managed_students
      return Student.none unless Current.semester

      ids = Student.active.where(
        campuse_id: Current.campuse.id,
        grade_id: allowed_grade_ids
      ).pluck(:id)
      managed_ids = GradeDirectorAssignment
        .for_students(ids, campuse: Current.campuse, semester: Current.semester)
        .select { |_student_id, director| director == Current.user }
        .keys
      Student.where(id: managed_ids, campuse_id: Current.campuse.id)
    end

    def managed_director_for(student)
      return nil unless Current.semester

      GradeDirectorAssignment.for_students(
        [ student.id ], campuse: Current.campuse, semester: Current.semester
      )[student.id]
    end

    def index_back_path
      admin_student_exclusions_path(
        status: params[:status].presence,
        grade_id: params[:grade_id].presence,
        semester_id: params[:semester_id].presence,
        name: params[:name].presence,
        page: params[:page].presence
      )
    end
end
