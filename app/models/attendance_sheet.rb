class AttendanceSheet
  HEADER_ROW = 3
  DATA_START_ROW = 4

  STATUS_FILLS = {
    "normal" => "DCFCE7",
    "filled" => "DCFCE7",
    "absent" => "FEE2E2",
    "personal_leave" => "FEF3C7",
    "sick_leave" => "FEF3C7",
    "quit" => "E2E8F0",
    "transfer" => "E2E8F0",
    "transfer_in" => "E2E8F0",
    "external_makeup" => "DBEAFE"
  }.freeze

  LEGEND = "√ 正常 · 补 补课 · 外补 外班补课 · 缺 缺课 · 事 事假 · 病 病假 · 退 退课 · 转 转出 · 入 转入"

  def self.build_styles(workbook)
    styles = workbook.styles

    {
      title: styles.add_style(sz: 14, b: true, alignment: { horizontal: :center, vertical: :center }, **XlsxStyle::BORDER),
      label: styles.add_style(b: true, fg_color: "475569", **XlsxStyle::BORDER),
      value: styles.add_style(**XlsxStyle::BORDER),
      header: styles.add_style(
        b: true,
        bg_color: "F1F5F9",
        alignment: { horizontal: :center, vertical: :center, wrap_text: true },
        **XlsxStyle::BORDER
      ),
      name: styles.add_style(alignment: { horizontal: :left }, **XlsxStyle::BORDER),
      cell: styles.add_style(alignment: { horizontal: :center }, **XlsxStyle::BORDER),
      muted: styles.add_style(fg_color: "94A3B8", alignment: { horizontal: :center }, **XlsxStyle::BORDER),
      legend: styles.add_style(fg_color: "64748B", sz: 9, **XlsxStyle::BORDER),
      status: STATUS_FILLS.transform_values { |fill|
        styles.add_style(bg_color: fill, alignment: { horizontal: :center }, **XlsxStyle::BORDER)
      }
    }
  end

  def initialize(semester_klass, sheet_name: nil, attendances: nil, makeup_attendances: nil, source_makeup_attendances: nil)
    @semester_klass = semester_klass
    @sheet_name = sheet_name
    @courses = if semester_klass.courses.loaded?
      semester_klass.courses.sort_by(&:seq)
    else
      semester_klass.courses.order(:seq).to_a
    end
    @klass_students = if semester_klass.klass_students.loaded?
      semester_klass.klass_students.to_a
    else
      semester_klass.klass_students.includes(:student).to_a
    end
    @attendances = attendances || Attendance.where(course_id: @courses.map(&:id))
      .index_by { |attendance| [ attendance.course_id, attendance.klass_student_id ] }
    @makeup_by_student = (makeup_attendances || MakeupAttendance
      .where(semester_klass_id: semester_klass.id)
      .includes(:student, :source_semester_klass)
      .to_a)
      .group_by(&:student_id)
    @source_makeup_by_cell = (source_makeup_attendances || MakeupAttendance
      .where(source_semester_klass_id: semester_klass.id)
      .where.not(source_course_id: nil)
      .to_a)
      .group_by { |record| [ record.source_course_id, record.student_id ] }
  end

  def add_to(workbook, styles: nil)
    styles ||= self.class.build_styles(workbook)

    workbook.add_worksheet(name: sheet_name) do |sheet|
      build_header(sheet, styles)
      build_rows(sheet, styles)
      decorate(sheet)
    end
  end

  def to_xlsx
    package = Axlsx::Package.new
    package.use_shared_strings = true
    add_to(package.workbook)
    package.to_stream.read
  end

  private
    def build_header(sheet, styles)
      XlsxStyle.merged_row(sheet, title_text, styles[:title], columns)
      XlsxStyle.merged_row(sheet, LEGEND, styles[:legend], columns)

      headers = [ "学员" ] + @courses.map { |course| course_header(course) }
      sheet.add_row(headers, style: styles[:header])
    end

    def build_rows(sheet, styles)
      @klass_students.each do |klass_student|
        values = [ klass_student.student.identity_label ]
        cell_styles = [ styles[:name] ]

        @courses.each do |course|
          attendance = @attendances[[ course.id, klass_student.id ]]

          if course.started?
            if attendance
              external_makeup = attendance.status.in?(MakeupAttendance::SOURCE_STATUSES) &&
                @source_makeup_by_cell[[ course.id, klass_student.student_id ]].present?
              values << (external_makeup ? "外补" : attendance.status_label)
              cell_styles << (external_makeup ? (styles[:status]["external_makeup"] || styles[:cell]) : (styles[:status][attendance.status] || styles[:cell]))
            else
              values << "—"
              cell_styles << styles[:cell]
            end
          else
            values << "未开"
            cell_styles << styles[:muted]
          end
        end

        sheet.add_row(values, style: cell_styles)
      end

      @makeup_by_student.each_value do |records|
        record = records.first
        values = [ "#{record.student.identity_label}（补课 · 来自 #{record.source_semester_klass.name}）" ]
        cell_styles = [ styles[:name] ]

        @courses.each do |course|
          if records.any? { |item| item.course_id == course.id }
            values << "补"
            cell_styles << (styles[:status]["filled"] || styles[:cell])
          else
            values << "—"
            cell_styles << styles[:cell]
          end
        end

        sheet.add_row(values, style: cell_styles)
      end

      build_summary_rows(sheet, styles)
    end

    def build_summary_rows(sheet, styles)
      summary_styles = [ styles[:label] ] + Array.new(@courses.size, styles[:cell])
      sheet.add_row([ "任课老师签名" ] + Array.new(@courses.size), style: summary_styles)
      sheet.add_row([ "点到老师签名" ] + Array.new(@courses.size), style: summary_styles)
      sheet.add_row(
        [ "实到人数" ] + @courses.map { |course| present_count(course) },
        style: summary_styles
      )
      sheet.add_row(
        [ "上课日期" ] + @courses.map { |course| course.start_date&.strftime("%Y-%m-%d") },
        style: summary_styles
      )
    end

    def present_count(course)
      return unless course.started?

      @klass_students.count do |klass_student|
        attendance = @attendances[[ course.id, klass_student.id ]]
        attendance && attendance.status.in?(%w[normal filled])
      end
    end

    def title_text
      klass = @semester_klass
      title = "#{klass.semester.name}点到表(#{klass.name}"
      title += "【#{schedule_label}】" if schedule_label.present?
      title += "（#{klass.classroom.name})" if klass.classroom
      title + teacher_name
    end

    def teacher_name
      @semester_klass.teacher&.name || "未指定教师"
    end

    def schedule_label
      klass = @semester_klass
      day_label = klass.semester.daily? ? nil : SemesterKlass::DAY_TYPE_LABELS[klass.day_type]&.delete_suffix("班")
      slot = klass.time_slot
      time_label = slot ? "#{period_label(slot.start_time)}#{clock_label(slot.start_time)}-#{clock_label(slot.end_time)}" : nil
      "#{day_label}#{time_label}".presence
    end

    def period_label(time)
      case time.hour
      when 0...12 then "上午"
      when 12 then "中午"
      when 13...18 then "下午"
      else "晚上"
      end
    end

    def clock_label(time)
      hour = time.hour % 12
      hour = 12 if hour.zero?
      format("%d:%02d", hour, time.min)
    end

    def decorate(sheet)
      sheet.sheet_view.show_grid_lines = false
      sheet.sheet_view.pane do |pane|
        pane.state = :frozen
        pane.top_left_cell = "B#{DATA_START_ROW}"
        pane.x_split = 1
        pane.y_split = HEADER_ROW
        pane.active_pane = :bottom_right
      end
      sheet.column_widths(18, *Array.new(@courses.size, 9))

      row_count = @klass_students.size + @makeup_by_student.size
      return if row_count.zero?

      data_end_row = DATA_START_ROW + row_count - 1
      sheet.auto_filter = "A#{HEADER_ROW}:#{last_column}#{data_end_row}"
    end

    def course_header(course)
      state = course.start_date ? course.start_date.strftime("%m-%d") : "未开"
      "第#{course.seq}课\n#{state}"
    end

    def columns
      1 + @courses.size
    end

    def last_column
      Axlsx.col_ref(columns - 1)
    end

    def sheet_name
      @sheet_name || "#{@semester_klass.name} 考勤".gsub(/[\[\]:*?\/\\]/, "-")[0, 31]
    end
end
