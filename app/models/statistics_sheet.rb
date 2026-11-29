class StatisticsSheet
  DETAIL_HEADERS = %w[年级 项目 班级数 预留基数(科次) 实际预留(科次) 预留率].freeze
  SUMMARY_NOTE = "基数、实际预留、预留率均按“科次”（人-科，一人报多科各计一次，同一科目跨班级只计一次）；" \
    "新增按“人数”（姓名+年级去重，按分类学期在班口径；有下学期时即下学期，如“暑续秋”看秋季新增）。".freeze

  def initialize(report:, grade_report: nil, grade_filter_summary: nil,
                 statement_report: nil, statement_filter_summary: nil)
    @report = report
    @grade_report = grade_report
    @grade_filter_summary = grade_filter_summary
    @statement_report = statement_report
    @statement_filter_summary = statement_filter_summary
  end

  def to_xlsx
    package = Axlsx::Package.new
    package.use_shared_strings = true
    workbook = package.workbook
    styles = build_styles(workbook)

    workbook.add_worksheet(name: "明细") { |sheet| build_detail(sheet, styles) }
    workbook.add_worksheet(name: "汇总") { |sheet| build_summary(sheet, styles) }
    workbook.add_worksheet(name: "新增分类汇总") { |sheet| build_category_summary(sheet, styles) }

    [ [ "new", "纯新生" ], [ "expand", "拓科" ], [ "return", "回流" ] ].each do |key, sheet_name|
      workbook.add_worksheet(name: sheet_name) { |sheet| build_list(sheet, styles, key) }
    end

    if @statement_report
      StatementSheet.new(
        rows: @statement_report.rows,
        summary: @statement_report.summary,
        campuse: @report.campuse,
        semester: @report.semester,
        filter_summary: @statement_filter_summary || "全部班级",
        main_sheet_name: "班级预留报表",
        detail_sheet_name: "班级预留学员明细"
      ).add_to_workbook(workbook)
    end

    if @grade_report
      GradeReportSheet.new(
        rows: @grade_report.rows,
        summary: @grade_report.summary,
        campuse: @report.campuse,
        filter_summary: @grade_filter_summary || "全部学期",
        main_sheet_name: "新增拓科回流报表",
        detail_sheet_name: "新增拓科回流学员明细"
      ).add_to_workbook(workbook)
    end

    package.to_stream.read
  end

  private
    def build_styles(workbook)
      styles = workbook.styles

      {
        title: styles.add_style(
          sz: 14, b: true, alignment: { horizontal: :center, vertical: :center, wrap_text: true },
          **XlsxStyle::BORDER
        ),
        note: styles.add_style(
          sz: 9, fg_color: "64748B",
          alignment: { horizontal: :left, vertical: :center, wrap_text: true },
          **XlsxStyle::BORDER
        ),
        section: styles.add_style(
          b: true, bg_color: "E2E8F0", alignment: { horizontal: :left, vertical: :center },
          **XlsxStyle::BORDER
        ),
        header: styles.add_style(
          b: true, bg_color: "F1F5F9",
          alignment: { horizontal: :center, vertical: :center, wrap_text: true },
          **XlsxStyle::BORDER
        ),
        cell: styles.add_style(alignment: { horizontal: :center, vertical: :center }, **XlsxStyle::BORDER),
        text: styles.add_style(alignment: { horizontal: :left, vertical: :center }, **XlsxStyle::BORDER),
        percent: styles.add_style(
          alignment: { horizontal: :center, vertical: :center }, format_code: "0.00%", **XlsxStyle::BORDER
        ),
        total: styles.add_style(
          b: true, bg_color: "F8FAFC", alignment: { horizontal: :center }, **XlsxStyle::BORDER
        ),
        total_label: styles.add_style(
          b: true, bg_color: "F8FAFC", alignment: { horizontal: :left }, **XlsxStyle::BORDER
        ),
        total_percent: styles.add_style(
          b: true, bg_color: "F8FAFC", alignment: { horizontal: :center },
          format_code: "0.00%", **XlsxStyle::BORDER
        )
      }
    end

    def build_detail(sheet, styles)
      columns = DETAIL_HEADERS.size
      add_title(sheet, "#{range_label} · 预留率统计明细（分科目 / 分班型）", styles, columns)
      add_note(sheet, summary_note, styles, columns)
      sheet.add_row(Array.new(columns))
      sheet.add_row(DETAIL_HEADERS, style: header_style(styles, columns))

      add_section(sheet, "一、按科目统计（各年级 → 全校）", styles, columns)
      @report.subject_rows.each do |row|
        sheet.add_row(
          [ row.grade.name, row.subject.name, row.class_count, row.base_count, row.reserve_count, row.reserve_rate ],
          style: [ styles[:cell], styles[:cell], styles[:cell], styles[:cell], styles[:cell], styles[:percent] ]
        )
      end
      add_detail_total(sheet, styles, @report.subject_rows)

      sheet.add_row(Array.new(columns))
      add_section(sheet, "二、按班型统计（各年级 → 全校）", styles, columns)
      @report.genre_rows.each do |row|
        sheet.add_row(
          [ row.grade.name, row.genre, row.class_count, row.base_count, row.reserve_count, row.reserve_rate ],
          style: [ styles[:cell], styles[:cell], styles[:cell], styles[:cell], styles[:cell], styles[:percent] ]
        )
      end
      add_detail_total(sheet, styles, @report.genre_rows)

      sheet.sheet_view.show_grid_lines = false
      freeze_rows(sheet, 4)
      sheet.column_widths(12, 18, 10, 16, 16, 12)
    end

    def add_detail_total(sheet, styles, rows)
      base = rows.sum(&:base_count)
      reserve = rows.sum(&:reserve_count)
      sheet.add_row(
        [ "全校合计", nil, rows.sum(&:class_count), base, reserve, rate(reserve, base) ],
        style: [
          styles[:total_label], styles[:total], styles[:total],
          styles[:total], styles[:total], styles[:total_percent]
        ]
      )
    end

    def build_summary(sheet, styles)
      columns = 5
      add_title(sheet, "#{range_label} · 培训学校预留汇总", styles, columns)
      add_note(sheet, summary_note, styles, columns)
      sheet.add_row(Array.new(columns))

      add_section(sheet, "一、各年级汇总", styles, columns)
      sheet.add_row(
        %w[年级 基数(科次) 预留(科次) 预留比例 新增(人数)],
        style: header_style(styles, columns)
      )
      @report.grade_rows.each do |row|
        sheet.add_row(
          [ row.grade.name, row.base_count, row.reserve_count, row.reserve_rate, row.new_total_count ],
          style: [ styles[:cell], styles[:cell], styles[:cell], styles[:percent], styles[:cell] ]
        )
      end
      add_summary_total(sheet, styles, columns, @report.grade_rows, include_new: true)

      sheet.add_row(Array.new(columns))
      add_section(sheet, "二、各科目汇总", styles, columns)
      sheet.add_row(%w[科目 基数(科次) 预留(科次) 预留比例], style: header_style(styles, 4))
      @report.subject_totals.each do |subject, base, reserve|
        sheet.add_row(
          [ subject.name, base, reserve, rate(reserve, base) ],
          style: [ styles[:cell], styles[:cell], styles[:cell], styles[:percent] ]
        )
      end
      add_summary_total(
        sheet, styles, columns,
        @report.subject_totals.map { |subject, base, reserve| [ subject, base, reserve ] }
      )

      sheet.add_row(Array.new(columns))
      add_section(sheet, "三、各班型汇总", styles, columns)
      sheet.add_row(%w[班型 基数(科次) 预留(科次) 预留比例], style: header_style(styles, 4))
      @report.genre_totals.each do |genre, base, reserve|
        sheet.add_row(
          [ genre, base, reserve, rate(reserve, base) ],
          style: [ styles[:cell], styles[:cell], styles[:cell], styles[:percent] ]
        )
      end
      add_summary_total(
        sheet, styles, columns,
        @report.genre_totals.map { |genre, base, reserve| [ genre, base, reserve ] }
      )

      sheet.add_row(Array.new(columns))
      add_section(sheet, "四、全校总汇总", styles, columns)
      [
        [ "预留总人数", @report.reserved_person_count, styles[:cell] ],
        [ "基数(班容量)合计", @report.base_count, styles[:cell] ],
        [ "全校总预留比例", @report.reserve_rate, styles[:percent] ],
        [ "全校新增总人数", @report.new_total_count, styles[:cell] ]
      ].each do |label, value, value_style|
        sheet.add_row([ label, value ], style: [ styles[:total_label], value_style ])
      end

      sheet.sheet_view.show_grid_lines = false
      sheet.column_widths(22, 14, 14, 12, 12)
    end

    # rows 为 [label, base, reserve] 或带 new_count 的 GradeRow，按前两项求和
    def add_summary_total(sheet, styles, columns, rows, include_new: false)
      base = rows.sum { |row| row.is_a?(Array) ? row[1] : row.base_count }
      reserve = rows.sum { |row| row.is_a?(Array) ? row[2] : row.reserve_count }
      values = [ "合计", base, reserve, rate(reserve, base) ]
      style = [ styles[:total_label], styles[:total], styles[:total], styles[:total_percent] ]

      if include_new
        values << rows.sum(&:new_total_count)
        style << styles[:total]
      end

      values << nil while values.size < columns
      style.concat(Array.new(columns - style.size, styles[:total])) while style.size < columns
      sheet.add_row(values, style:)
    end

    def build_category_summary(sheet, styles)
      grade_names = @report.grades.map { |grade| grade.name.sub(/年级\z/, "") }
      columns = 4 + grade_names.size + 1
      add_title(sheet, "#{classification_range_label} 新增生源分类汇总（纯新生 · 拓科 · 回流）", styles, columns)
      add_note(sheet, category_note, styles, columns)
      sheet.add_row(Array.new(columns))
      sheet.add_row(
        [ "分类", "人数(按人去重)", "占新增比例", "占当季比例", *grade_names, "说明" ],
        style: header_style(styles, columns)
      )

      @report.category_rows.each do |row|
        sheet.add_row(
          [
            row.label, row.count, rate(row.count, @report.new_total_count),
            rate(row.count, @report.semester_active_count),
            *@report.grades.map { |grade| row.grade_counts[grade.id].to_i },
            row.description
          ],
          style: category_style(styles, columns)
        )
      end

      grade_totals = @report.grades.map do |grade|
        @report.category_rows.sum { |row| row.grade_counts[grade.id].to_i }
      end
      sheet.add_row(
        [
          "新增合计", @report.new_total_count, rate(@report.new_total_count, @report.new_total_count),
          rate(@report.new_total_count, @report.semester_active_count), *grade_totals, nil
        ],
        style: Array.new(columns, styles[:total])
      )

      sheet.sheet_view.show_grid_lines = false
      freeze_rows(sheet, 4)
      sheet.column_widths(12, 16, 12, 12, *Array.new(grade_names.size, 8), 36)
    end

    def category_style(styles, columns)
      [
        styles[:cell], styles[:cell], styles[:percent], styles[:percent],
        *Array.new(columns - 5, styles[:cell]), styles[:text]
      ]
    end

    def build_list(sheet, styles, key)
      columns = 5
      title = [ @report.category_title(key), classification_semester_label ].compact.join(" · ")
      add_title(sheet, title, styles, columns)
      sheet.add_row(%w[序号 姓名 年级 当季所报学科 新增学科], style: header_style(styles, columns))

      entries = @report.detail_entries(key)
      if entries.empty?
        XlsxStyle.merged_row(sheet, "暂无学员", styles[:cell], columns)
      else
        entries.each.with_index(1) do |detail, index|
          sheet.add_row(
            [
              index, detail.entry.name, detail.grade.name,
              Array(detail.entry.subjects).join("、"),
              Array(detail.entry.added_subjects).join("、")
            ],
            style: [ styles[:cell], styles[:text], styles[:cell], styles[:text], styles[:text] ]
          )
        end
        sheet.auto_filter = "A2:E#{entries.size + 2}"
      end

      sheet.sheet_view.show_grid_lines = false
      freeze_rows(sheet, 2)
      sheet.column_widths(8, 16, 10, 24, 18)
    end

    def add_title(sheet, text, styles, columns)
      XlsxStyle.merged_row(sheet, text, styles[:title], columns)
      sheet.rows.last.height = 28
    end

    def add_note(sheet, text, styles, columns)
      XlsxStyle.merged_row(sheet, text, styles[:note], columns)
      sheet.rows.last.height = 32
    end

    def add_section(sheet, text, styles, columns)
      XlsxStyle.merged_row(sheet, text, styles[:section], columns)
    end

    def header_style(styles, columns)
      Array.new(columns, styles[:header])
    end

    def freeze_rows(sheet, split)
      sheet.sheet_view.pane do |pane|
        pane.state = :frozen
        pane.top_left_cell = "A#{split + 1}"
        pane.y_split = split
        pane.active_pane = :bottom_left
      end
    end

    def semester_label
      @report.semester&.name || "未选择学期"
    end

    # 新增/拓科/回流所属学期：有下学期时即下学期
    def classification_semester_label
      @report.classification_semester&.name || semester_label
    end

    def classification_range_label
      target = @report.target_semester&.name
      target ? "#{semester_label} → #{target}" : classification_semester_label
    end

    def category_note
      classification = @report.classification_semester
      return "纯新生=此前任何一季都没读过；拓科=上学期在读、本学期新增学科；回流=上过课但上学期缺席、本学期回归。" unless classification

      previous = classification.related_previous_semester
      expanded = if previous
        "拓科=#{previous.name}在读、#{classification.name}新增学科；回流=上过课但#{previous.name}缺席、#{classification.name}回归"
      else
        "拓科=上学期在读、#{classification.name}新增学科；回流=上过课但上学期缺席、#{classification.name}回归"
      end
      "纯新生=#{classification.name}首次入班，此前任何一季都没读过；#{expanded}。" \
        "占比=该类人数÷#{classification.name}新增总人数；占当季比例=该类人数÷#{classification.name}在读人数。"
    end

    def range_label
      target = @report.target_semester&.name || "未设置下学期"
      "#{@report.semester.name} → #{target}"
    end

    def summary_note
      target = @report.target_semester&.name
      suffix = "基数=统计学期在班学员（人-科，同一科目跨班只计一次）"
      suffix += "；实际预留=#{target}同科目班实际出勤达标" if target
      "#{SUMMARY_NOTE}#{suffix}。"
    end

    def rate(numerator, denominator)
      denominator.to_i.zero? ? 0.0 : numerator.to_f / denominator
    end
end
