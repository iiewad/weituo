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

    entries = CourseCalendar.new(
      semester: @semester,
      klasses: @selected_klass ? [ @selected_klass ] : @klasses
    ).entries(@range)

    @entries_by_date = @range.each_with_object({}) { |date, grouped| grouped[date] = [] }
    entries.each { |entry| @entries_by_date[entry.date] << entry }
  end

  private
    # 班级筛选下拉：当前学期、当前校区、授权年级内可见班级，随阶段筛选收窄
    def calendar_klasses
      return [] if @semester.nil?

      scope = visible_klasses(@semester.semester_klasses)
      scope = scope.where(phase: @phase) if @phase
      scope.includes(:grade, :subject).to_a.sort_by { |klass| [ klass.grade.level, klass.display_order_key ] }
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
