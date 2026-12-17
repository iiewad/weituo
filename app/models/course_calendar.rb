# 课程日历聚合：把「已开课」的真实上课日期与「未开课」的校历计划日期合并成按天展示的条目。
# 只读对象，不产生任何写操作；已开课以 start_date 为准，未开课按班级上课日映射校历。
class CourseCalendar
  # planned 为 true 表示课次未开课，日期来自校历计划而非实际开课日期
  Entry = Struct.new(:date, :course, :planned, keyword_init: true) do
    def planned?
      planned
    end

    # 已开课且日期为今天、当前时间落在有效时段内
    def in_progress?(now = Time.current)
      return false if planned? || date != now.to_date

      slot = course.effective_time_slot
      return false if slot.nil?

      now_seconds = seconds_since_midnight(now)
      seconds_since_midnight(slot.start_time) <= now_seconds &&
        now_seconds < seconds_since_midnight(slot.end_time)
    end

    private
      def seconds_since_midnight(time)
        time.hour * 3600 + time.min * 60 + time.sec
      end
  end

  COURSE_INCLUDES = [
    :time_slot,
    :classroom,
    { semester_klass: [ :semester, :grade, :subject, :teacher, :time_slot, :classroom ] }
  ].freeze

  def initialize(semester:, klasses:)
    @semester = semester
    @klasses = klasses.to_a
  end

  # 指定日期区间内的条目，按日期 → 开始时间 → 班级顺序 → 课次排序
  def entries(range)
    return [] if @semester.nil? || @klasses.empty?

    (started_entries(range) + planned_entries(range)).sort_by { |entry| sort_key(entry) }
  end

  private
    def klass_ids
      @klass_ids ||= @klasses.map(&:id)
    end

    # 已开课：真实开课日期，含改期后的日期
    def started_entries(range)
      Course.where(semester_klass_id: klass_ids, start_date: range)
            .includes(COURSE_INCLUDES)
            .map { |course| Entry.new(date: course.start_date, course: course, planned: false) }
    end

    # 未开课：班级上课日 + 校历得到计划日期；未绑定上课日或校历缺该课次时不展示
    def planned_entries(range)
      seqs = planned_seqs(range)
      return [] if seqs.empty?

      Course.where(semester_klass_id: klass_ids, start_date: nil, seq: seqs)
            .includes(COURSE_INCLUDES)
            .filter_map do |course|
              date = calendar_dates_for(course.semester_klass.calendar_day_type)[course.seq]
              next unless date && range.cover?(date)

              Entry.new(date: date, course: course, planned: true)
            end
    end

    # 命中区间的课次序号；一次遍历所有班级的计划日期表，避免逐班查询
    def planned_seqs(range)
      @klasses.each_with_object([]) do |klass, seqs|
        calendar_dates_for(klass.calendar_day_type).each do |seq, date|
          seqs << seq if range.cover?(date)
        end
      end.uniq
    end

    # 校历日期表按 day_type 缓存：周末学期最多 saturday / sunday 两份，按天学期最多 phase1 / phase2 两份
    def calendar_dates_for(day_type)
      return {} if day_type.blank?

      @calendar_dates ||= {}
      @calendar_dates[day_type] ||= @semester.calendar_dates_for(day_type)
    end

    def sort_key(entry)
      slot = entry.course.effective_time_slot
      [ entry.date, slot ? seconds_since_midnight(slot.start_time) : 86_400,
        entry.course.semester_klass.display_order_key, entry.course.seq ]
    end

    def seconds_since_midnight(time)
      time.hour * 3600 + time.min * 60 + time.sec
    end
end
