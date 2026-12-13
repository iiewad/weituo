class Admin::TimeSlotsController < AdminController
  before_action -> { require_capability!(:manage_time_slots) }

  def index
    @time_slots = Current.campuse.time_slots.order(:start_time, :end_time)
  end

  def create
    time_slot = Current.campuse.time_slots.new(time_slot_params)

    if time_slot.save
      redirect_to admin_time_slots_path, notice: "时段已添加"
    else
      redirect_to admin_time_slots_path, alert: "时段添加失败，#{time_slot.errors.full_messages.join("；")}"
    end
  end

  # 粘贴文本批量导入时段：每行一个「开始-结束」
  def import
    text = params[:time_slots_text].to_s
    if text.strip.blank?
      redirect_to admin_time_slots_path, alert: "请粘贴时段文本"
      return
    end

    created, skipped = TimeSlot.add_by_text(Current.campuse.id, text)
    if created.zero?
      redirect_to admin_time_slots_path, alert: "没有新增时段，请检查格式、时间倒置或是否已存在"
    else
      parts = [ "新增 #{created} 个时段" ]
      parts << "跳过 #{skipped} 行（格式无效、时间倒置或已存在）" if skipped.positive?
      redirect_to admin_time_slots_path, notice: parts.join("，")
    end
  end

  def update
    time_slot = Current.campuse.time_slots.find(params[:id])

    if time_slot.update(time_slot_params)
      redirect_to admin_time_slots_path, notice: "时段已更新"
    else
      redirect_to admin_time_slots_path, alert: "时段更新失败，#{time_slot.errors.full_messages.join("；")}"
    end
  end

  def destroy
    time_slot = Current.campuse.time_slots.find(params[:id])

    if time_slot.destroy
      redirect_to admin_time_slots_path, notice: "时段已删除"
    else
      redirect_to admin_time_slots_path, alert: "时段删除失败，#{time_slot.errors.full_messages.join("；")}"
    end
  end

  private
    def time_slot_params
      params.require(:time_slot).permit(:start_time, :end_time)
    end
end
