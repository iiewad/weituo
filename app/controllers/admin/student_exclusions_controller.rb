class Admin::StudentExclusionsController < AdminController
  PER_PAGE = 30

  before_action -> { require_capability!(:view_student_exclusions, message: "无权限访问该页面") }
  before_action -> { require_capability!(:request_student_exclusion, message: "无权限发起排除申请") }, only: %i[create create_batch]
  before_action -> { require_capability!(:review_student_exclusion, message: "无权限审批排除申请") }, only: %i[approve reject revoke]

  def index
    @status_param = selected_status_param
    @status = @status_param == "all" ? nil : @status_param
    @grade_id = params[:grade_id].presence
    @semester_id = params[:semester_id].presence
    @semesters = Current.campuse.semesters.order(seq: :desc)
    @name = params[:name].to_s.strip
    @status_counts = semester_scoped_exclusions.group(:status).count
    @exclusions = filtered_scope
      .includes(:semester, :requested_by, :reviewed_by, :revoked_by, :rich_text_reason, student: [ :grade, :campuse ])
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

    exclusion = StudentExclusion.new(exclusion_attributes_for(student, params[:reason].to_s))
    if exclusion.save
      notice = direct_approval? ? "已排除 #{student.name}，立即生效" : "已提交 #{student.name} 的排除申请，等待审批"
      redirect_to admin_student_exclusions_path(status: direct_approval? ? "approved" : "pending"), notice: notice
    else
      redirect_to admin_student_exclusions_path, alert: "提交失败，#{exclusion.errors.full_messages.join("；")}"
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to admin_student_exclusions_path, alert: "该学员已有待审批或已通过的排除记录"
  end

  # 班级考勤页勾选学员后批量发起排除。排除绑定班级所在学期（当前学期），
  # 已排除 / 审批中、已删除、以及年级主任无权管理的学员会被跳过。
  def create_batch
    klass = find_operational_klass!(params[:id])
    unless Current.semester && klass.semester_id == Current.semester.id
      redirect_to admin_semester_klass_path(klass), alert: "只能对当前学期的班级排除预留统计"
      return
    end

    reason = params[:reason].to_s
    if ActionText::Content.new(reason).to_plain_text.strip.blank?
      redirect_to admin_semester_klass_path(klass), alert: "请填写排除原因"
      return
    end

    klass_students = klass.klass_students.where(id: params[:ids]).includes(:student).to_a
    if klass_students.empty?
      redirect_to admin_semester_klass_path(klass), alert: "请选择要排除的学员"
      return
    end

    excluded_ids = StudentExclusion.active
      .where(semester_id: klass.semester_id, student_id: klass_students.map(&:student_id))
      .pluck(:student_id).to_set
    candidates, skipped = klass_students.partition do |klass_student|
      student = klass_student.student
      student.deleted_at.nil? && !excluded_ids.include?(student.id) &&
        !(grade_director? && managed_director_for(student) != Current.user)
    end

    created = 0
    failures = 0
    candidates.each do |klass_student|
      StudentExclusion.create!(exclusion_attributes_for(klass_student.student, reason))
      created += 1
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      failures += 1
    end

    message = direct_approval? ? "已排除 #{created} 名学员，立即生效" : "已提交 #{created} 名学员的排除申请，等待审批"
    message += "；跳过 #{skipped.size} 名已排除、已删除或无权管理的学员" if skipped.any?
    message += "；#{failures} 名提交失败" if failures.positive?
    if created.positive?
      redirect_to admin_semester_klass_path(klass), notice: message
    else
      redirect_to admin_semester_klass_path(klass), alert: message
    end
  end

  def approve
    exclusion = visible_exclusions.find(params[:id])
    return unless operational_exclusion?(exclusion)

    if exclusion.approve!(reviewer: Current.user, note: params[:review_note])
      log_corrected_write(exclusion.semester, "排除通过", exclusion)
      redirect_to index_back_path, notice: "已通过 #{exclusion.student.name} 的排除申请"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  def reject
    exclusion = visible_exclusions.find(params[:id])
    return unless operational_exclusion?(exclusion)

    if exclusion.reject!(reviewer: Current.user, note: params[:review_note])
      log_corrected_write(exclusion.semester, "排除驳回", exclusion)
      redirect_to index_back_path, notice: "已驳回 #{exclusion.student.name} 的排除申请"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  def revoke
    exclusion = visible_exclusions.find(params[:id])
    return unless operational_exclusion?(exclusion)

    if exclusion.revoke!(actor: Current.user, note: params[:revoke_note])
      log_corrected_write(exclusion.semester, "排除撤销", exclusion)
      redirect_to index_back_path, notice: "已撤销 #{exclusion.student.name} 的排除，恢复参与统计"
    else
      redirect_to index_back_path, alert: exclusion.errors.full_messages.join("；")
    end
  end

  private
    # 平板 / 后台共用的发起口径：管理员与超级管理员直接生效，年级主任待审批
    def exclusion_attributes_for(student, reason)
      attributes = {
        campuse: Current.campuse,
        semester: Current.semester,
        student: student,
        reason: reason,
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
      attributes
    end

    def selected_status_param
      value = params[:status].presence
      return value if value == "all" || StudentExclusion::STATUSES.key?(value)

      reviewer? ? "pending" : "all"
    end

    def reviewer?
      access.can?(:review_student_exclusion)
    end

    # 当前学期照常；阶段4：历史学期处于有效临时解锁时可补审批 / 撤销
    def operational_exclusion?(exclusion)
      return true if SemesterWritePolicy.correctable?(exclusion.semester)

      redirect_to index_back_path,
        alert: "只能审批或撤销当前学期的排除申请，#{SemesterWritePolicy.message_for(exclusion.semester, requirement: :operational)}"
      false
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
        .includes(:grade, :campuse)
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
