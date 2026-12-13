class Admin::CoursesController < AdminController
  def start
    @sk = campuse_writable_klasses.find(params[:semester_klass_id])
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
  # 首节日期可自定义，之后各节按间隔天数累加（默认今天 / 7 天）
  def start_through
    @sk = campuse_writable_klasses.find(params[:semester_klass_id])
    through_seq = params[:through_seq].to_i
    courses = @sk.courses.where(seq: ..through_seq).where(start_date: nil).order(:seq).to_a

    if through_seq <= 0 || courses.empty?
      redirect_to course_page_path, alert: "所选课次已开课或不存在"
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

  # 修改已开课课次的开课日期：默认只改当前课次，
  # 勾选「后续已开课课次按间隔顺延」时把后面已开课的课次按新日期逐个累加
  def reschedule
    @sk = campuse_writable_klasses.find(params[:semester_klass_id])
    @course = @sk.courses.find(params[:id])

    unless @course.started?
      redirect_to course_page_path, alert: "第 #{@course.seq} 课尚未开课，请先开课"
      return
    end

    date = parse_date(params[:start_date])
    if date.nil?
      redirect_to course_page_path, alert: "开课日期无效，请重新选择"
      return
    end

    cascade = params[:cascade].to_s.in?(%w[1 true])
    interval = parse_interval_days
    later_seqs = @course.later_started_courses.map(&:seq)
    @course.reschedule!(date, cascade: cascade, interval_days: interval)

    notice = "第 #{@course.seq} 课开课日期已改为 #{date.strftime("%m-%d")}"
    if cascade && later_seqs.any?
      last_date = date + later_seqs.size * interval
      range = later_seqs.size == 1 ? "第 #{later_seqs.first} 课" : "第 #{later_seqs.first}–#{later_seqs.last} 课"
      notice += "，#{range}已按 #{interval} 天顺延（至 #{last_date.strftime("%m-%d")}）"
    end
    redirect_to course_page_path, notice: notice
  end

  # 调整单个课次的教室：留空表示跟随班级默认教室
  def update_classroom
    @sk = campuse_writable_klasses.find(params[:semester_klass_id])
    @course = @sk.courses.find(params[:id])
    classroom = params[:classroom_id].presence && Current.campuse.classrooms.find_by(id: params[:classroom_id])

    if params[:classroom_id].present? && classroom.nil?
      redirect_to course_page_path, alert: "所选教室不存在或不属于当前校区"
      return
    end

    if @course.update(classroom: classroom)
      ahoy.track "调整课次教室", klass_id: @sk.id, course_id: @course.id, seq: @course.seq,
        classroom_id: classroom&.id, channel: analytics_channel
      notice = if classroom
        "第 #{@course.seq} 课教室已改为 #{classroom.name}"
      else
        "第 #{@course.seq} 课已恢复跟随班级默认教室"
      end
      redirect_to course_page_path, notice: notice
    else
      redirect_to course_page_path, alert: "第 #{@course.seq} 课教室调整失败，#{@course.errors.full_messages.join("；")}"
    end
  end

  # 调整单个课次的时段：留空表示跟随班级默认时段
  def update_time_slot
    @sk = campuse_writable_klasses.find(params[:semester_klass_id])
    @course = @sk.courses.find(params[:id])
    time_slot = params[:time_slot_id].presence && Current.campuse.time_slots.find_by(id: params[:time_slot_id])

    if params[:time_slot_id].present? && time_slot.nil?
      redirect_to course_page_path, alert: "所选时段不存在或不属于当前校区"
      return
    end

    if @course.update(time_slot: time_slot)
      ahoy.track "调整课次时段", klass_id: @sk.id, course_id: @course.id, seq: @course.seq,
        time_slot_id: time_slot&.id, channel: analytics_channel
      notice = if time_slot
        "第 #{@course.seq} 课时段已改为 #{time_slot.label}"
      else
        "第 #{@course.seq} 课已恢复跟随班级默认时段"
      end
      redirect_to course_page_path, notice: notice
    else
      redirect_to course_page_path, alert: "第 #{@course.seq} 课时段调整失败，#{@course.errors.full_messages.join("；")}"
    end
  end

  private
  # 开课 / 批量开课 / 改日期后的回跳页；手机端 /m 子类覆盖成手机考勤页
  def course_page_path
    admin_semester_klass_path(@sk)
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
end
