class Admin::CoursesController < AdminController
  def start
    @sk = find_operational_klass!(params[:semester_klass_id])
    @course = @sk.courses.find(params[:id])

    if @course.start!
      ahoy.track "开课", klass_id: @sk.id, course_id: @course.id, seq: @course.seq, channel: analytics_channel
      redirect_to course_page_path, notice: "第 #{@course.seq} 课考勤已开始"
    elsif @course.started?
      redirect_to course_page_path, alert: "第 #{@course.seq} 课已开课，无需重复操作"
    else
      blocked = @sk.courses.where("seq < ?", @course.seq).where(start_date: nil).order(:seq).first
      redirect_to course_page_path,
        alert: "请先开第 #{blocked.seq} 课，开课需按课次顺序进行"
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to course_page_path, alert: "该课次正在开课，请刷新后重试"
  end

  # 批量开课：把截至所选课次的未开课课次按顺序依次开课；
  # 首节日期可自定义，之后各节按间隔天数累加（默认今天 / 7 天）；
  # use_calendar=1 时按班级绑定的上课日取校历日期，每节各用自己的日期
  def start_through
    @sk = find_operational_klass!(params[:semester_klass_id])
    through_seq = params[:through_seq].to_i
    courses = @sk.courses.where(seq: ..through_seq).where(start_date: nil).order(:seq).to_a

    if through_seq <= 0 || courses.empty?
      redirect_to course_page_path, alert: "所选课次已开课或不存在"
      return
    end

    if params[:use_calendar].to_s.in?(%w[1 true])
      start_through_by_calendar(courses)
      return
    end

    first_date = parse_start_date
    interval = parse_interval_days
    ActiveRecord::Base.transaction { courses.each_with_index { |course, i| course.start!(first_date + i * interval) } }
    last_date = first_date + (courses.size - 1) * interval
    first_seq = courses.first.seq
    ahoy.track "批量开课", klass_id: @sk.id, from_seq: first_seq, to_seq: courses.last.seq,
      count: courses.size, channel: analytics_channel
    notice = if first_seq == courses.last.seq
      "第 #{first_seq} 课考勤已开始（#{first_date.strftime("%m-%d")}）"
    else
      "已开第 #{first_seq}–#{courses.last.seq} 课（#{first_date.strftime("%m-%d")} ~ #{last_date.strftime("%m-%d")}）"
    end
    redirect_to course_page_path, notice: notice
  rescue ActiveRecord::RecordNotUnique
    redirect_to course_page_path, alert: "开课发生冲突，请刷新后重试"
  end

  # 按校历校正：把已开课且有校历日期的课次改成校历日期；不 cascade、不自动开课
  def sync_calendar
    @sk = find_operational_klass!(params[:semester_klass_id])
    if @sk.calendar_day_type.blank?
      redirect_to course_page_path, alert: "本班还没有绑定上课日（周六班 / 周日班），请先编辑班级选择上课日"
      return
    end

    dates = @sk.calendar_dates
    if dates.empty?
      redirect_to course_page_path, alert: "本学期还没有录入校历，请先到「校历」页补全日期"
      return
    end

    updated_seqs = []
    @sk.courses.where.not(start_date: nil).order(:seq).each do |course|
      date = dates[course.seq]
      next if date.blank? || course.start_date == date

      course.reschedule!(date)
      updated_seqs << course.seq
    end
    ahoy.track "按校历校正课次日期", klass_id: @sk.id, updated_seqs: updated_seqs, channel: analytics_channel

    if updated_seqs.empty?
      redirect_to course_page_path, notice: "已开课课次已与校历一致，无需校正"
    else
      redirect_to course_page_path, notice: "已按校历校正第 #{updated_seqs.join("、")} 课的日期"
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to course_page_path, alert: "按校历校正失败，#{e.record.errors.full_messages.join("；")}"
  end

  # 统一调整课次的教室、时段与开课日期；日期只对已开课课次生效，
  # 勾选「后续已开课课次按间隔顺延」时把后面已开课的课次按新日期逐个累加
  def update_settings
    @sk = find_prep_editable_klass!(params[:semester_klass_id])
    @course = @sk.courses.find(params[:id])
    # 下学期准备态可调未开课课次的教室 / 时段；已开课课次（回退保留数据）的日期重排仍属运营操作
    if SemesterWritePolicy.preparing?(@sk.semester) && @course.started?
      redirect_to course_page_path, alert: "下学期准备阶段不能调整已开课课次，请等该学期成为当前学期后操作。"
      return
    end

    classroom = params[:classroom_id].presence && Current.campuse.classrooms.find_by(id: params[:classroom_id])
    if params[:classroom_id].present? && classroom.nil?
      redirect_to course_page_path, alert: "所选教室不存在或不属于当前校区"
      return
    end

    time_slot = params[:time_slot_id].presence && Current.campuse.time_slots.find_by(id: params[:time_slot_id])
    if params[:time_slot_id].present? && time_slot.nil?
      redirect_to course_page_path, alert: "所选时段不存在或不属于当前校区"
      return
    end

    date = nil
    if @course.started?
      date = parse_date(params[:start_date])
      if date.nil?
        redirect_to course_page_path, alert: "开课日期无效，请重新选择"
        return
      end
    end

    cascade = params[:cascade].to_s.in?(%w[1 true])
    interval = parse_interval_days
    later_seqs = @course.later_started_courses.map(&:seq)

    Course.transaction do
      @course.update!(classroom: classroom, time_slot: time_slot)
      @course.reschedule!(date, cascade: cascade, interval_days: interval) if date
    end

    log_corrected_write(@sk.semester, "课次设置更正", @course)
    ahoy.track "调整课次设置", klass_id: @sk.id, course_id: @course.id, seq: @course.seq,
      classroom_id: classroom&.id, time_slot_id: time_slot&.id,
      start_date: date&.iso8601, cascade: cascade, channel: analytics_channel

    redirect_to course_page_path, notice: course_settings_notice(date, cascade, interval, later_seqs)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to course_page_path, alert: "第 #{@course.seq} 课设置更新失败，#{e.record.errors.full_messages.join("；")}"
  end

  private
  # 开课 / 批量开课 / 改日期后的回跳页；手机端 /m 子类覆盖成手机考勤页
  def course_page_path
    admin_semester_klass_path(@sk)
  end

  # 按校历批量开课：每节用校历里该次的日期；缺任何一节的日期则整批不保存
  def start_through_by_calendar(courses)
    day_type = @sk.calendar_day_type
    if day_type.blank?
      redirect_to course_page_path, alert: "本班还没有绑定上课日（周六班 / 周日班），请先编辑班级选择上课日"
      return
    end

    dates = @sk.calendar_dates
    missing = courses.reject { |course| dates[course.seq] }.map(&:seq)
    if missing.any?
      redirect_to course_page_path, alert: "校历缺少第 #{missing.join("、")} 次的日期，请先到「校历」页补全"
      return
    end

    ActiveRecord::Base.transaction { courses.each { |course| course.start!(dates[course.seq]) } }
    first_date = dates[courses.first.seq]
    last_date = dates[courses.last.seq]
    ahoy.track "按校历批量开课", klass_id: @sk.id, from_seq: courses.first.seq, to_seq: courses.last.seq,
      count: courses.size, day_type: day_type, channel: analytics_channel
    notice = if courses.size == 1
      "第 #{courses.first.seq} 课考勤已开始（#{first_date.strftime("%m-%d")}）"
    else
      "已按校历开第 #{courses.first.seq}–#{courses.last.seq} 课（#{first_date.strftime("%m-%d")} ~ #{last_date.strftime("%m-%d")}）"
    end
    redirect_to course_page_path, notice: notice
  rescue ActiveRecord::RecordNotUnique
    redirect_to course_page_path, alert: "开课发生冲突，请刷新后重试"
  end

  # 只接受明确的 YYYY-MM-DD；Date.parse 会放过「60310-02-02」这类串，写库时才炸
  def parse_date(value)
    Date.strptime(value.to_s, "%Y-%m-%d")
  rescue Date::Error, TypeError
    nil
  end

  # 批量开课解析失败时回落到今天，不打断整批开课
  def parse_start_date
    parse_date(params[:start_date]) || Date.today
  end

  def parse_interval_days
    return 7 if params[:interval_days].blank?
    params[:interval_days].to_i.clamp(0, 365)
  end

  def course_settings_notice(date, cascade, interval, later_seqs)
    parts = []
    if date
      text = "开课日期 #{date.strftime("%m-%d")}"
      if cascade && later_seqs.any?
        last_date = date + later_seqs.size * interval
        range = later_seqs.size == 1 ? "第 #{later_seqs.first} 课" : "第 #{later_seqs.first}–#{later_seqs.last} 课"
        text += "，#{range}按 #{interval} 天顺延（至 #{last_date.strftime("%m-%d")}）"
      end
      parts << text
    end
    parts << "教室 #{@course.classroom&.name || "跟随班级默认"}"
    parts << "时段 #{@course.time_slot&.label || "跟随班级默认"}"
    "第 #{@course.seq} 课设置已更新（#{parts.join("；")}）"
  end
end
