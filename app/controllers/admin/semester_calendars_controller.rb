class Admin::SemesterCalendarsController < AdminController
  before_action -> { require_capability!(:manage_semesters) }

  def show
    @semesters = Current.campuse.semesters.order(:seq)
    @semester = @semesters.find_by(id: params[:semester_id]) || Current.semester || @semesters.first
    return if @semester.blank?

    @row_count = row_count_for(@semester)
    entries = @semester.semester_calendar_entries.order(:seq, :day_type).to_a
    @entries_by_seq = entries.group_by(&:seq).transform_values { |rows| rows.index_by(&:day_type) }
    @day_type_counts = @semester.semester_klasses.group(:day_type).count
    @phase_counts = @semester.semester_klasses.group(:phase).count.transform_keys(&:to_i)
  end

  def update
    @semester = Current.campuse.semesters.find(params[:semester_id])
    unless SemesterWritePolicy.preparable?(@semester)
      redirect_to admin_semester_calendar_path(semester_id: @semester.id, rows: params[:rows]),
        alert: SemesterWritePolicy.message_for(@semester, requirement: :preparation)
      return
    end

    @errors = []
    stats = { saved: 0, deleted: 0 }
    SemesterCalendarEntry.transaction do
      submitted_rows.each do |seq, row|
        break if @errors.any?

        apply_row(seq, row, stats)
      end
      raise ActiveRecord::Rollback if @errors.any?
    end

    if @errors.any?
      redirect_to admin_semester_calendar_path(semester_id: @semester.id, rows: params[:rows]),
        alert: "校历保存失败，#{@errors.join("；")}"
    else
      ahoy.track "保存校历", semester_id: @semester.id, saved: stats[:saved], deleted: stats[:deleted],
        channel: analytics_channel
      redirect_to admin_semester_calendar_path(semester_id: @semester.id, rows: params[:rows]),
        notice: "校历已保存（更新 #{stats[:saved]} 条，清除 #{stats[:deleted]} 条）"
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to admin_semester_calendar_path(semester_id: @semester.id, rows: params[:rows]),
      alert: "校历正在被其他操作修改，请刷新后重试"
  end

  private
    def row_count_for(semester)
      requested = params[:rows].presence&.to_i
      return requested.clamp(1, 60) if requested

      [ semester.semester_calendar_entries.maximum(:seq),
        semester.semester_klasses.maximum(:times),
        20 ].compact.max.clamp(1, 60)
    end

    # 只处理表单渲染出的行数范围；缩小行数不会删除范围之外的既有条目
    def submitted_rows
      entries = params[:entries]
      return [] unless entries.respond_to?(:each_pair)

      max_seq = params[:rows].to_i.clamp(1, 60)
      entries.each_pair.filter_map do |seq, row|
        seq = seq.to_i
        [ seq, row ] if seq.between?(1, max_seq)
      end
    end

    def apply_row(seq, row, stats)
      if @semester.daily?
        apply_daily_row(seq, row, stats)
      else
        apply_weekend_row(seq, row, stats)
      end
    end

    def apply_weekend_row(seq, row, stats)
      saturday = parse_row_date(row[:saturday_date], seq, "周六班")
      return if @errors.any?

      sunday = parse_row_date(row[:sunday_date], seq, "周日班")
      return if @errors.any?

      note = row[:note].to_s.strip
      if saturday.nil? && sunday.nil?
        stats[:deleted] += destroy_entries(seq, %w[saturday sunday])
        return
      end

      # 备注跟有日期的行一起保存：优先周六班行，只有周日日期时存周日行
      if saturday.present?
        stats[:saved] += upsert_entry(seq, "saturday", saturday, note)
        stats[:deleted] += destroy_entries(seq, %w[sunday]) if sunday.blank?
      else
        stats[:deleted] += destroy_entries(seq, %w[saturday])
      end

      if sunday.present?
        stats[:saved] += upsert_entry(seq, "sunday", sunday, saturday.present? ? nil : note)
      end
    end

    def apply_daily_row(seq, row, stats)
      phase1 = parse_row_date(row[:phase1_date], seq, "一期")
      return if @errors.any?

      phase2 = parse_row_date(row[:phase2_date], seq, "二期")
      return if @errors.any?

      note = row[:note].to_s.strip
      if phase1.nil? && phase2.nil?
        stats[:deleted] += destroy_entries(seq, %w[phase1 phase2])
        return
      end

      # 备注跟有日期的行一起保存：优先一期行，只有二期日期时存二期行
      if phase1.present?
        stats[:saved] += upsert_entry(seq, "phase1", phase1, note)
        stats[:deleted] += destroy_entries(seq, %w[phase2]) if phase2.blank?
      else
        stats[:deleted] += destroy_entries(seq, %w[phase1])
      end

      if phase2.present?
        stats[:saved] += upsert_entry(seq, "phase2", phase2, phase1.present? ? nil : note)
      end
    end

    # 返回新增/更新条数；备注留空时清掉旧备注
    def upsert_entry(seq, day_type, date, note)
      entry = @semester.semester_calendar_entries.find_or_initialize_by(seq: seq, day_type: day_type)
      entry.date = date
      entry.note = note.presence
      return 0 unless entry.changed?

      entry.save!
      1
    rescue ActiveRecord::RecordInvalid => e
      @errors << "第 #{seq} 次：#{e.record.errors.full_messages.join("；")}"
      0
    end

    def destroy_entries(seq, day_types)
      @semester.semester_calendar_entries.where(seq: seq, day_type: day_types).delete_all
    end

    def parse_row_date(value, seq, label)
      text = value.to_s.strip
      return if text.blank?

      Date.strptime(text, "%Y-%m-%d")
    rescue Date::Error
      @errors << "第 #{seq} 次#{label}日期无效"
      nil
    end
end
