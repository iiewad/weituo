class Admin::SemestersController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def index
    # 只看归属于我：按班级归属（grade_director_id）圈学期；管理员 / 经理默认不勾选，年级主任默认勾选
    @mine = params.key?(:mine) ? params[:mine].present? : access.grade_director?
    semesters = Current.campuse.semesters.order(:seq)
    klass_scope = SemesterKlass.where(semester_id: semesters.select(:id))
    klass_scope = klass_scope.where(grade_director_id: Current.user.id) if @mine
    @klass_counts = klass_scope.group(:semester_id).count
    @semesters = @mine ? semesters.where(id: klass_scope.select(:semester_id)) : semesters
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

    if semester.update(semester_params)
      redirect_to admin_semesters_path(params.permit(:mine)), notice: "学期已更新"
    else
      redirect_to admin_semesters_path(params.permit(:mine)), alert: "学期更新失败，#{semester.errors.full_messages.join("；")}"
    end
  end

  # 学期删除会级联删除其下班级、课次、考勤与预留记录，不可恢复；确认提示在视图里
  def destroy
    semester = Current.campuse.semesters.find(params[:id])

    semester.destroy
    redirect_to admin_semesters_path(params.permit(:mine)), notice: "学期「#{semester.name}」已删除"
  end

  private
    def semester_params
      params.require(:semester).permit(:name, :seq, :current, :calendar_type)
    end
end
