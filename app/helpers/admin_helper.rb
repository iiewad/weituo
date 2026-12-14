module AdminHelper
  WEEKDAY_LABELS = %w[周日 周一 周二 周三 周四 周五 周六].freeze

  def calendar_weekday_label(date)
    WEEKDAY_LABELS[date.wday]
  end

  # 课程日历的日期标题：2026-12-14 周一
  def calendar_date_label(date)
    "#{date.strftime("%Y-%m-%d")} #{calendar_weekday_label(date)}"
  end
end
