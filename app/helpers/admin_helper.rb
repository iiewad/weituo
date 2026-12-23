module AdminHelper
  WEEKDAY_LABELS = %w[周日 周一 周二 周三 周四 周五 周六].freeze

  def calendar_weekday_label(date)
    WEEKDAY_LABELS[date.wday]
  end

  # 课程日历的日期标题：2026-12-14 周一
  def calendar_date_label(date)
    "#{date.strftime("%Y-%m-%d")} #{calendar_weekday_label(date)}"
  end

  # 课程卡：可进入考勤页的渲染为链接，否则（如年级主任查看非授权年级）渲染为只读卡片
  def course_calendar_entry_tag(klass, linkable:, options: {}, &block)
    if linkable
      link_to admin_semester_klass_path(klass), options, &block
    else
      content_tag(:div, options.merge(title: "仅可查看课程安排"), &block)
    end
  end
end
