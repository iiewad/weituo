module Admin::AnalyticsHelper
  # 访问与事件时间统一按北京时间展示（格式与分日口径一致）。
  def beijing_time(time)
    time&.in_time_zone(Admin::AnalyticsController::BEIJING)&.strftime("%Y-%m-%d %H:%M")
  end
end
