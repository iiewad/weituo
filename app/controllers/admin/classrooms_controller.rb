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

  # 粘贴文本批量导入教室：每行「名称」或「名称,容量」
  def import
    text = params[:classrooms_text].to_s
    if text.strip.blank?
      redirect_to admin_classrooms_path, alert: "请粘贴教室文本"
      return
    end

    created, skipped = Classroom.add_by_text(Current.campuse.id, text)
    if created.zero?
      redirect_to admin_classrooms_path, alert: "没有新增教室，请检查格式、容量或是否已存在"
    else
      parts = [ "新增 #{created} 个教室" ]
      parts << "跳过 #{skipped} 行（格式无效、容量无效或已存在）" if skipped.positive?
      redirect_to admin_classrooms_path, notice: parts.join("，")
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

    if classroom.destroy
      redirect_to admin_classrooms_path, notice: "教室已删除"
    else
      redirect_to admin_classrooms_path, alert: "教室删除失败，#{classroom.errors.full_messages.join("；")}"
    end
  end

  private
    def classroom_params
      params.require(:classroom).permit(:name, :capacity, :remark)
    end
end
