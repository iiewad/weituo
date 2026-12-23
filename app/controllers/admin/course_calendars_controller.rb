class Admin::CourseCalendarsController < AdminController
  VIEW_MODES = %w[day week].freeze
  PHASE_VALUES = %w[1 2].freeze

  def show
    @view_mode = VIEW_MODES.include?(params[:view]) ? params[:view] : "day"
    @date = parse_date(params[:date]) || Date.current
    @range = @view_mode == "week" ? @date.all_week(:monday) : (@date..@date)

    @semesters = Current.campuse.semesters.order(seq: :desc)
    @semester = selected_semester
    @phase = parse_phase
    @klasses = calendar_klasses
    @selected_klass = @klasses.find { |klass| klass.id == params[:klass_id].to_i }
    @linkable_klass_ids = calendar_linkable_klass_ids

    entries = CourseCalendar.new(
      semester: @semester,
      klasses: @selected_klass ? [ @selected_klass ] : @klasses
    ).entries(@range)

    @entries_by_date = @range.each_with_object({}) { |date, grouped| grouped[date] = [] }
    entries.each { |entry| @entries_by_date[entry.date] << entry }

    build_day_matrix if @view_mode == "day"
  end

  private
    # 日视图矩阵：行 = 当天出现的时段（按开始时间，未设置排最后），列 = 当天出现的教室（按名称，未设置排最后）
    def build_day_matrix
      day_entries = @entries_by_date.fetch(@date, [])

      @day_slots = day_entries.map { |entry| entry.course.effective_time_slot }.uniq
                             .sort_by { |slot| slot ? [ 0, slot_seconds(slot.start_time) ] : [ 1, 0 ] }
      @day_rooms = day_entries.map { |entry| entry.course.effective_classroom }.uniq
                             .sort_by { |room| room ? [ 0, room.name.to_s ] : [ 1, "" ] }
      @day_cells = day_entries.group_by do |entry|
        [ entry.course.effective_time_slot, entry.course.effective_classroom ]
      end
    end

    def slot_seconds(time)
      time.hour * 3600 + time.min * 60 + time.sec
    end

    # 班级筛选下拉：年级主任可查看当前校区全部年级的课程安排（只读）；管理员 / 经理仍按授权年级
    def calendar_klasses
      return [] if @semester.nil?

      scope = grade_director? ? @semester.semester_klasses : visible_klasses(@semester.semester_klasses)
      scope = scope.where(phase: @phase) if @phase
      scope.includes(:grade, :subject).to_a.sort_by { |klass| [ klass.grade.level, klass.display_order_key ] }
    end

    # 可进入班级考勤页的课程卡范围：仍按授权年级，年级主任查看非授权年级班级时只展示不跳转
    def calendar_linkable_klass_ids
      return [] if @semester.nil?

      visible_klasses(@semester.semester_klasses).pluck(:id)
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def parse_phase
      value = params[:phase].to_s
      value.in?(PHASE_VALUES) ? value.to_i : nil
    end
end
