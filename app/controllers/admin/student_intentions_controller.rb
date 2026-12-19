class Admin::StudentIntentionsController < AdminController
  before_action -> { require_capability!(:manage_students, message: "无权限访问该页面") }

  # 意向随学员管理权限；年级主任限授权年级
  def upsert
    student = editable_student_scope.find_by(id: params[:student_id])
    subject = Subject.where(campuse_id: Current.campuse.id).find_by(id: params[:subject_id])
    if student.blank? || subject.blank?
      redirect_back fallback_location: admin_students_path, alert: "学员或科目不在当前授权范围内"
      return
    end

    result = StudentIntentionService.upsert(
      student: student, subject: subject,
      intention: params[:intention], note: params[:note], actor: Current.user
    )
    flash_intention_result(result, student)
  end

  def convert
    intention = StudentIntention
      .joins(:student)
      .where(students: { campuse_id: Current.campuse.id })
      .find_by(id: params[:id])
    if intention.blank? || !editable_student_scope.exists?(id: intention.student_id)
      redirect_back fallback_location: admin_students_path, alert: "意向记录不存在或不在当前授权范围内"
      return
    end

    result = StudentIntentionService.convert(intention, actor: Current.user)
    flash_intention_result(result, intention.student)
  end

  # 新学员预登记：未入班学员直接建下学期预留（源班级为空，不进当前学期名单与统计）
  def pre_register
    student = editable_student_scope.find_by(id: params[:student_id])
    subject = Subject.where(campuse_id: Current.campuse.id).find_by(id: params[:subject_id])
    if student.blank? || subject.blank?
      redirect_back fallback_location: admin_student_follow_ups_path, alert: "学员或科目不在当前授权范围内"
      return
    end

    result = StudentIntentionService.pre_register(
      student: student, subject: subject, genre: params[:genre], actor: Current.user
    )
    case result.kind
    when :created
      redirect_back fallback_location: admin_student_follow_ups_path,
        notice: "#{result.message}可在「预留表」中查看。"
    when :skipped
      redirect_back fallback_location: admin_student_follow_ups_path, alert: result.message
    else
      redirect_back fallback_location: admin_student_follow_ups_path, alert: result.message
    end
  end

  private
    def flash_intention_result(result, student)
      target = admin_students_path(anchor: "student-row-#{student.id}")
      case result.kind
      when :ok
        label = StudentIntention.intention_label(result.intention.intention)
        subject_name = result.intention.subject.name
        redirect_to target, notice: "已记录「#{subject_name}」下学期意向：#{label}。不续报学员不进入下学期预留名单。"
      when :created
        redirect_to target, notice: "#{result.message}可在「预留表」中查看。"
      else
        redirect_to target, alert: result.message
      end
    end

    def editable_student_scope
      access.editable_students(Student.active)
    end
end
