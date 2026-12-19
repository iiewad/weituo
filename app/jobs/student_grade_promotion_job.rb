# 阶段 5 起停用：年度升年级改为 admin/manager 在「升年级」页预览并确认执行（见 GradePromotion 模型）。
# recurring 调度已移除；此 Job 仅为兼容历史入队或旧的手动触发路径保留，不再改动任何数据。
class StudentGradePromotionJob < ApplicationJob
  queue_as :default

  def perform
    Rails.logger.warn(
      "StudentGradePromotionJob 已停用：7/1 自动升年级改为「升年级」页的年度批次（预览+确认执行），本次触发未改动任何数据。"
    )
  end
end
