class Admin::ClassroomsController < AdminController
  before_action -> { require_capability!(:manage_classrooms) }

  def index
    @classrooms = Current.campuse.classrooms.order(:name)
  end

  def create
    classroom = Current.campuse.classrooms.new(classroom_params)

    if classroom.save
      redirect_to admin_classrooms_path, notice: "教室已添加"
    else
      redirect_to admin_classrooms_path, alert: "教室添加失败，#{classroom.errors.full_messages.join("；")}"
    end
  end

  def update
    classroom = Current.campuse.classrooms.find(params[:id])

    if classroom.update(classroom_params)
      redirect_to admin_classrooms_path, notice: "教室已更新"
    else
      redirect_to admin_classrooms_path, alert: "教室更新失败，#{classroom.errors.full_messages.join("；")}"
    end
  end

  def destroy
    classroom = Current.campuse.classrooms.find(params[:id])
    classroom.destroy
    redirect_to admin_classrooms_path, notice: "教室已删除"
  end

  private
    def classroom_params
      params.require(:classroom).permit(:name, :capacity, :remark)
    end
end
