class Admin::SemestersController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def index
    @semesters = Current.campuse.semesters.order(:seq)
    @klass_counts = SemesterKlass.where(semester_id: @semesters.select(:id)).group(:semester_id).count
  end

  def create
    semester = Current.campuse.semesters.new(semester_params)

    if semester.save
      redirect_to admin_semesters_path, notice: "学期已添加"
    else
      redirect_to admin_semesters_path, alert: "学期添加失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  def update
    semester = Current.campuse.semesters.find(params[:id])
    # 阶段 1 收紧：seq 创建后不可改；历史学期整体只读；设为当前只能向后切；学期类型仅当前/下学期可调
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
      redirect_to admin_semesters_path, alert: "当前学期不能直接删除，请先将其他学期设为当前学期"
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
      return "历史学期已归档锁定，仅可查看，不能修改" if semester.historical?

      if submitted.key?(:seq) && submitted[:seq].present? && submitted[:seq].to_i != semester.seq
        return "学期序号创建后不可修改，如需调整顺序请删除重建（仅无业务数据的空学期可删）"
      end

      if submitted.key?(:current)
        if truthy_param?(submitted[:current])
          current = Semester.effective_current(semester.campuse_id)
          if current && !semester.current? && semester.seq <= current.seq
            return "「设为当前」只能向后切换：晚于当前学期「#{current.name}」的学期才能成为新的当前学期"
          end
        elsif semester.current?
          return "不能取消当前学期标记，请直接切换到更晚的学期"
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
