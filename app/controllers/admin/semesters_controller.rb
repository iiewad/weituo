class Admin::SemestersController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def index
    @semesters = Current.campuse.semesters.order(:seq)
    @klass_counts = SemesterKlass.where(semester_id: @semesters.select(:id)).group(:semester_id).count
    @current_semester = Semester.effective_current(Current.campuse.id)
    @next_semester = @current_semester&.related_next_semester
    # 回退入口仅超级管理员，且存在上一学期时可退
    @rollback_previous = access.admin? ? @current_semester&.related_previous_semester : nil
    # 阶段4：历史行「解锁 X 次 · 更正 N 条」（解锁事件轮数 + 解锁期写操作留痕条数）
    @correction_counts = SemesterAuditLog.where(event: "corrected_write", to_semester_id: @semesters.select(:id))
      .group(:to_semester_id).count
    @unlock_counts = SemesterAuditLog.where(event: "unlock", to_semester_id: @semesters.select(:id))
      .group(:to_semester_id).count
  end

  def create
    semester = Current.campuse.semesters.new(semester_params)
    # 阶段 2：新建学期不允许直接抢占当前标记（首个空学期由模型回调自动成为当前）
    if truthy_param?(semester_params[:current]) && Current.campuse.semesters.exists?
      redirect_to admin_semesters_path, alert: "新添加的学期不会成为当前学期；切换请从学期列表的「切换到下学期」完成"
      return
    end

    if semester.save
      redirect_to admin_semesters_path, notice: "学期已添加"
    else
      redirect_to admin_semesters_path, alert: "学期添加失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  def update
    semester = Current.campuse.semesters.find(params[:id])
    # 阶段 2 收紧：seq 创建后不可改；历史学期整体只读；当前学期切换一律走切换服务；学期类型仅当前/下学期可调
    denial = semester_update_denial(semester)
    if denial
      redirect_to admin_semesters_path, alert: denial
      return
    end

    if semester.update(semester_params)
      redirect_to admin_semesters_path, notice: "学期已更新"
    else
      redirect_to admin_semesters_path, alert: "学期更新失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  # 学期删除会级联删除其下班级、课次、考勤、预留、考试与成绩、年级科目、校历、排除与沟通记录，不可恢复；
  # 当前学期需先切换，确认提示在视图里
  def destroy
    semester = Current.campuse.semesters.find(params[:id])
    if semester.current?
      redirect_to admin_semesters_path, alert: "当前学期不能直接删除，请先通过「切换到下学期」推进当前学期"
      return
    end

    if semester.destroy
      redirect_to admin_semesters_path, notice: "学期「#{semester.name}」已删除"
    else
      redirect_to admin_semesters_path, alert: "学期删除失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  private
    def semester_update_denial(semester)
      submitted = semester_params
      if semester.historical?
        return semester.correction_unlocked? ? "临时解锁仅用于更正，不支持修改学期名称、序号或类型，也不支持删除学期、班级或学员。" : "该学期为历史学期，已锁定只读；如需更正请联系超级管理员临时解锁。"
      end

      if submitted.key?(:seq) && submitted[:seq].present? && submitted[:seq].to_i != semester.seq
        return "学期序号创建后不可修改，如需调整顺序请删除重建（仅无业务数据的空学期可删）"
      end

      if submitted.key?(:current)
        if truthy_param?(submitted[:current]) && !semester.current?
          return "切换当前学期请通过学期列表的「切换到下学期」完成（含结学期检查，仅可切换到紧邻的下学期）"
        elsif !truthy_param?(submitted[:current]) && semester.current?
          return "不能取消当前学期标记，如需回退请联系超级管理员使用「退回当前学期」"
        end
      end

      if submitted.key?(:calendar_type) && submitted[:calendar_type].present? &&
          submitted[:calendar_type] != semester.calendar_type && !SemesterWritePolicy.preparable?(semester)
        return "学期类型仅当前学期与下学期可以调整"
      end

      nil
    end

    def truthy_param?(value)
      %w[1 true on].include?(value.to_s)
    end

    def semester_params
      params.require(:semester).permit(:name, :seq, :current, :calendar_type)
    end
end
