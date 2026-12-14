require "roo"

module SeedImporter
  # 2026 秋季真实课表导入：课表、教师任课明细、县中周历三份 xlsx -> 城东当前学期。
  # 真实文件只从本地 tmp 读取，不进入仓库；测试只使用假数据。
  class RealAutumn
    class ImportError < StandardError; end

    TIMETABLE_FILENAME = "2026秋季课表.xlsx"
    ROSTER_FILENAME = "教师任课情况明细.xlsx"
    CALENDAR_FILENAME = "石门县2026年秋季学期中小学校周历表 - 副本.xlsx"
    TOTAL_SESSIONS = 17
    CLASS_TIMES = 17

    # 系统基准时段（负责人确认的时段字典，重建后必须存在）；
    # 与课表解析出的时段按（开始, 结束）精确去重合并，班级只按精确时间对匹配，不猜测。
    BASE_TIME_SLOTS = [
      [ "07:30", "10:00" ], [ "07:50", "10:20" ], [ "10:00", "12:30" ], [ "10:20", "12:50" ],
      [ "13:30", "16:00" ], [ "13:50", "16:20" ], [ "16:00", "18:30" ], [ "16:20", "18:50" ],
      [ "18:00", "20:20" ], [ "18:50", "21:20" ], [ "20:30", "22:30" ]
    ].freeze

    SUBJECT_BY_CHAR = { "数" => "数学", "英" => "英语", "物" => "物理", "化" => "化学" }.freeze
    GRADE_BY_CHAR = { "七" => 7, "八" => 8, "九" => 9 }.freeze
    GENRE_BY_LABEL = {
      "提" => "TG", "精" => "JY", "创新" => "XZ", "创" => "XZ",
      "兴" => "XQ", "贯通班" => "XQ"
    }.freeze
    ROSTER_GENRE_BY_HEADER = { "兴趣" => "XQ", "创新" => "XZ", "精英" => "JY", "提高" => "TG" }.freeze
    GENRE_RANK = { "TG" => 0, "JY" => 1, "XZ" => 2, "XQ" => 3, "CC" => 4 }.freeze
    GENRE_LABEL = { "TG" => "提高", "JY" => "精英", "XZ" => "创新", "XQ" => "兴趣", "CC" => "超常" }.freeze
    PHASE_BY_DAY_TYPE = { "saturday" => 1, "sunday" => 2 }.freeze
    WEEKDAY_HEADERS = { "周一" => :monday, "周二" => :tuesday, "周三" => :wednesday,
                        "周四" => :thursday, "周五" => :friday, "周六" => :saturday, "周日" => :sunday }.freeze
    # 名单里同姓的“小/大”别名按名单顺序消歧，避免把真实姓名写进代码。
    ALIAS_INDEX = { [ "数学", "小盛" ] => 0, [ "数学", "大盛" ] => 1 }.freeze

    module Text
      def self.clean(value)
        value.to_s
          .gsub(/<[^>]*>/, "")
          .gsub("&nbsp;", " ")
          .gsub("\u00a0", " ")
          .strip
      end

      def self.clean_rows(rows)
        rows.map { |row| Array(row).map { |value| clean(value) } }
      end
    end

    RawCell = Struct.new(:weekday, :cell_ref, :room_name, :room_capacity, :raw,
                         :row_start, :row_end, keyword_init: true)
    Unit = Struct.new(:weekday, :phase, :cell_ref, :room_name, :room_capacity, :grade_level,
                      :subject_name, :genre, :seq, :seq_hint, :teacher_tag, :teacher_name,
                      :secondary_tags, :supplement_teacher, :start_time, :end_time,
                      :time_source, :raw, :label, keyword_init: true)
    TeacherRow = Struct.new(:subject_name, :name, :grade_levels, :genres, keyword_init: true)
    TeacherSpec = Struct.new(:subject_name, :name, :grade_levels, :genres, :supplement, keyword_init: true)
    WeekRow = Struct.new(:week, :dates, :note, :row_index, keyword_init: true)
    Session = Struct.new(:seq, :day_type, :date, :source, :note, keyword_init: true)
    Plan = Struct.new(:units, :teachers, :sessions, :splits, :multi_teacher_cells,
                      :duplicates, :warnings, :stats, keyword_init: true)
    Result = Struct.new(:stats, :warnings, :report, keyword_init: true) do
      def report_text
        report
      end

      def summary_line
        "班级 #{stats[:classes]} / 课次 #{stats[:courses]} / 教师 #{stats[:teachers]} / 校历 #{stats[:calendar_entries]} 条"
      end
    end

    def initialize(campuse:, semester:, grades_by_level:, subjects_by_name:,
                   data_dir: nil, timetable_path: nil, roster_path: nil, calendar_path: nil,
                   timetable_rows: nil, roster_rows: nil, calendar_rows: nil,
                   calendar_sessions: nil, logger: Rails.logger)
      @campuse = campuse
      @semester = semester
      @grades_by_level = grades_by_level
      @subjects_by_name = subjects_by_name
      @data_dir = data_dir.presence || Rails.root.join("tmp").to_s
      @timetable_path = timetable_path.presence || File.join(@data_dir, TIMETABLE_FILENAME)
      @roster_path = roster_path.presence || File.join(@data_dir, ROSTER_FILENAME)
      @calendar_path = calendar_path.presence || File.join(@data_dir, CALENDAR_FILENAME)
      @timetable_rows = timetable_rows
      @roster_rows = roster_rows
      @calendar_rows = calendar_rows
      @calendar_sessions = calendar_sessions
      @logger = logger
    end

    def import!
      plan = build_plan
      persisted = Persister.new(campuse: @campuse, semester: @semester, plan:, logger: @logger).call
      stats = plan.stats.merge(persisted)
      Result.new(stats:, warnings: plan.warnings, report: build_report(plan, stats))
    end

    def build_plan
      warnings = []
      cells = TimetableParser.new(timetable_rows).parse.cells
      raise ImportError, "课表未解析出任何班级单元格" if cells.empty?

      unit_builder = UnitBuilder.new(cells, warnings:)
      units = unit_builder.build
      raise ImportError, "课表未解析出任何班级" if units.empty?

      roster = RosterParser.new(roster_rows).parse
      raise ImportError, "教师任课明细未解析出任何教师" if roster.empty?

      resolver = TeacherResolver.new(roster)
      resolve_teachers!(units, resolver, warnings)
      infer_genres!(units, warnings)
      duplicates = duplicate_groups(units)
      SeqAllocator.new(units, warnings:).allocate

      sessions = @calendar_sessions || CalendarParser.new(calendar_rows, warnings:).parse
      validate_sessions!(sessions)

      teacher_specs = build_teacher_specs(units, roster)
      stats = build_stats(units, sessions, teacher_specs)
      Plan.new(units:, teachers: teacher_specs, sessions:, splits: unit_builder.splits,
               multi_teacher_cells: unit_builder.multi_teacher_cells, duplicates:,
               warnings:, stats:)
    end

    private
      def timetable_rows
        @timetable_rows ||= load_rows(@timetable_path) do |rows|
          rows.any? { |row| row.any? { |value| value.to_s.include?("课表") } }
        end
      end

      def roster_rows
        @roster_rows ||= load_rows(@roster_path) do |rows|
          rows.any? { |row| row.any? { |value| value.to_s.include?("任课情况") } } ||
            rows.any? { |row| row.any? { |value| value.to_s.strip == "姓名" } && row.any? { |value| value.to_s.strip == "科目" } }
        end
      end

      def calendar_rows
        @calendar_rows ||= load_rows(@calendar_path) do |rows|
          rows.any? { |row| row.any? { |value| value.to_s.include?("周次") } }
        end
      end

      def load_rows(path)
        raise ImportError, "缺少真实数据文件：#{path}" unless File.file?(path)

        workbook = Roo::Spreadsheet.open(path, extension: :xlsx)
        workbook.sheets.each do |name|
          rows = workbook.sheet(name).to_a
          return rows if yield(rows)
        end
        raise ImportError, "未找到可解析的工作表：#{path}"
      rescue ImportError
        raise
      rescue StandardError => e
        raise ImportError, "读取 #{path} 失败：#{e.message}"
      end

      def resolve_teachers!(units, resolver, warnings)
        units.each do |unit|
          name, supplement, note = resolver.resolve(unit.subject_name, unit.teacher_tag)
          raise ImportError, "班级 #{unit.cell_ref} #{unit.raw} 缺少教师标记" if name.blank?

          unit.teacher_name = name
          unit.supplement_teacher = supplement
          warnings << note if note.present?
        end
      end

      def infer_genres!(units, warnings)
        units.each do |unit|
          next if unit.genre.present?

          references = units.select do |candidate|
            candidate.genre.present? &&
              candidate.grade_level == unit.grade_level && candidate.subject_name == unit.subject_name &&
              candidate.teacher_name == unit.teacher_name
          end
          genre = references.map(&:genre).max_by { |code| GENRE_RANK[code] } || "TG"
          unit.genre = genre
          detail = references.empty? ? "无同教师同年级同科目参照，回退提高班" : "参照同教师班级取最高班型"
          warnings << "无班型 #{unit.cell_ref} #{unit.raw} → #{GENRE_LABEL[genre]}（#{detail}）"
        end
      end

      # 重复格：同一天块内，同年级同科目同班型同教师、标签（去掉序号）相同，
      # 且至少两格都没写序号——课表把同类班级重复书写但不加序号区分，视为疑似重复格；
      # 仍按独立班级导入，只在报告里列出。写了序号的同类格属于正常并行班，不在此列。
      def duplicate_groups(units)
        groups = units.group_by do |unit|
          [ unit.weekday, unit.grade_level, unit.subject_name, unit.genre, unit.teacher_name, unit.label || unit.raw ]
        end
        groups.filter_map do |key, list|
          cell_refs = list.map(&:cell_ref).uniq
          next if cell_refs.size < 2 || list.count { |unit| unit.seq_hint.nil? } < 2

          { raw: list.map(&:raw).uniq.join(" / "), weekday: key.first, cell_refs: }
        end
      end

      def validate_sessions!(sessions)
        missing = (1..TOTAL_SESSIONS).flat_map do |seq|
          %w[saturday sunday].reject { |day_type| sessions.any? { |session| session.seq == seq && session.day_type == day_type } }
        end
        raise ImportError, "校历缺少日期：#{missing.join('、')}" if missing.any?

        duplicated = sessions.group_by { |session| [ session.seq, session.day_type ] }
          .select { |_key, list| list.size > 1 }
        raise ImportError, "校历日期重复：#{duplicated.keys.inspect}" if duplicated.any?
      end

      def build_teacher_specs(units, roster)
        specs = roster.map do |row|
          TeacherSpec.new(subject_name: row.subject_name, name: row.name, grade_levels: row.grade_levels,
                          genres: row.genres, supplement: false)
        end

        units.select(&:supplement_teacher).group_by { |unit| [ unit.subject_name, unit.teacher_name ] }
          .each do |(subject_name, name), list|
            specs << TeacherSpec.new(
              subject_name:, name:, grade_levels: list.map(&:grade_level).uniq.sort,
              genres: list.map(&:genre).uniq, supplement: true
            )
          end

        specs.group_by { |spec| [ spec.subject_name, spec.name ] }.map do |_key, list|
          first = list.first
          TeacherSpec.new(
            subject_name: first.subject_name, name: first.name,
            grade_levels: list.flat_map(&:grade_levels).uniq.sort,
            genres: list.flat_map(&:genres).uniq, supplement: list.any?(&:supplement)
          )
        end
      end

      def build_stats(units, sessions, teacher_specs)
        {
          classes: units.size,
          saturday_classes: units.count { |unit| unit.weekday == "saturday" },
          sunday_classes: units.count { |unit| unit.weekday == "sunday" },
          courses: units.size * CLASS_TIMES,
          teachers: teacher_specs.size,
          roster_teachers: teacher_specs.count { |spec| !spec.supplement },
          supplement_teachers: teacher_specs.count(&:supplement),
          time_slots: units.map { |unit| [ unit.start_time, unit.end_time ] }.uniq.size,
          classrooms: units.map(&:room_name).uniq.size,
          calendar_entries: sessions.size,
          genre_counts: units.group_by(&:genre).transform_values(&:size),
          subject_counts: units.group_by(&:subject_name).transform_values(&:size),
          grade_counts: units.group_by(&:grade_level).transform_values(&:size)
        }
      end

      def build_report(plan, stats)
        lines = []
        lines << "真实秋季导入报告（#{@campuse.name} / #{@semester.name}）"
        lines << "  班级 #{stats[:classes]}（周六 #{stats[:saturday_classes]} / 周日 #{stats[:sunday_classes]}）"
        lines << "  课次 #{stats[:courses]}（已开课 #{stats[:started_courses]} / 计划 #{stats[:planned_courses]}）"
        lines << "  教师 #{stats[:teachers]}（名单 #{stats[:roster_teachers]} + 课表补充 #{stats[:supplement_teachers]}）"
        lines << "  班型 #{plan.stats[:genre_counts].sort_by { |code, _| GENRE_RANK[code] }.map { |code, count| "#{GENRE_LABEL[code]} #{count}" }.join(' / ')}"
        lines << "  科目 #{plan.stats[:subject_counts].map { |name, count| "#{name} #{count}" }.join(' / ')}"
        lines << "  年级 #{plan.stats[:grade_counts].sort.map { |level, count| "#{level}年级 #{count}" }.join(' / ')}"
        lines << "  时段 #{stats[:real_time_slots]} 个 / 教室 #{stats[:real_classrooms]} 间"
        lines << "  学员 #{stats[:students]} 名 / 考勤 #{stats[:attendances]} 条（每班 10-20 名合成学员）"
        lines << "  学员规模小结：#{stats[:classes]} 班共 #{stats[:students]} 名合成学员（每班 #{stats[:student_min]}-#{stats[:student_max]} 名）"
        lines << "    年级分布：#{stats[:student_grade_counts].sort.map { |level, count| "#{level}年级 #{count}" }.join(' / ')}"
        lines << "  校历 #{stats[:calendar_entries]} 条（周六 #{stats[:saturday_sessions]} / 周日 #{stats[:sunday_sessions]}）"

        format_slot = ->(pair) { "#{pair[0]}-#{pair[1]}" }
        lines << "  时段合并小结：解析 #{stats[:time_slots_parsed]} 个 + 基准补充 #{stats[:time_slots_base]} 个 → 去重后 #{stats[:real_time_slots]} 个（重叠 #{stats[:time_slots_overlap].size}、新增 #{stats[:time_slots_added].size}）"
        lines << "    重叠明细：#{stats[:time_slots_overlap].map(&format_slot).join('、')}" if stats[:time_slots_overlap].any?
        lines << "    解析新增：#{stats[:time_slots_added].map(&format_slot).join('、')}" if stats[:time_slots_added].any?
        lines << "    基准独有：#{stats[:time_slots_base_only].map(&format_slot).join('、')}" if stats[:time_slots_base_only].any?
        if stats[:unmatched_time_slots].any?
          lines << "    时段异常清单（未匹配到字典，班级保留为未设置时段）："
          stats[:unmatched_time_slots].each { |item| lines << "      #{item[:cell_ref]} #{item[:raw]}" }
        else
          lines << "    时段异常清单：无"
        end

        supplements = plan.teachers.select(&:supplement)
        if supplements.any?
          lines << "  课表补充教师："
          supplements.each do |teacher|
            count = plan.units.count { |unit| unit.subject_name == teacher.subject_name && unit.teacher_name == teacher.name }
            lines << "    #{teacher.subject_name} #{teacher.name} #{count} 班（#{teacher.grade_levels.join('、')}年级，#{teacher.genres.map { |code| GENRE_LABEL[code] }.join('、')}）"
          end
        end

        if plan.splits.any?
          lines << "  拆分类单元格："
          plan.splits.each { |split| lines << "    #{split[:cell_ref]} #{split[:raw]} → #{split[:parts].join(' / ')}" }
        end

        if plan.multi_teacher_cells.any?
          lines << "  多教师单元格："
          plan.multi_teacher_cells.each do |cell|
            detail = cell[:assignments] ? cell[:assignments].map { |part, tag| "#{part}=#{tag}" }.join("，") : "主讲 #{cell[:primary]}，协同 #{cell[:secondary].join('、')}"
            lines << "    #{cell[:cell_ref]} #{cell[:raw]}（#{detail}）"
          end
        end

        if plan.duplicates.any?
          lines << "  疑似重复格（同块同标签同教师且多格未标序号，按独立班级导入）："
          plan.duplicates.each { |group| lines << "    #{group[:raw]} @ #{group[:cell_refs].join('、')}" }
        end

        lines << "  日期推导："
        plan.sessions.sort_by { |session| [ session.seq, session.day_type == "saturday" ? 0 : 1 ] }.each do |session|
          label = session.day_type == "saturday" ? "周六" : "周日"
          note = session.note.present? ? "（#{session.note}）" : ""
          lines << "    第#{session.seq}次 #{label} #{session.date.strftime('%Y-%m-%d')} [#{session.source}]#{note}"
        end

        if plan.warnings.any?
          lines << "  解析提示："
          plan.warnings.each { |warning| lines << "    - #{warning}" }
        end
        lines.join("\n")
      end

    class TimeRange
      PATTERN = /(\d{1,2})(?:[:：.]+(\d{1,2}))?\s*[-–—－~～至到]\s*(\d{1,2})(?:[:：.]+(\d{1,2}))?/

      def self.parse(text)
        match = text.to_s.match(PATTERN)
        return if match.nil?

        start_hour, start_minute, end_hour, end_minute = match.captures.map { |value| value&.to_i }
        start_minute ||= 0
        end_minute ||= 0
        return unless [ start_hour, end_hour ].all? { |hour| hour.between?(0, 23) }
        return unless [ start_minute, end_minute ].all? { |minute| minute.between?(0, 59) }

        start_hour += 12 if start_hour < 7
        end_hour += 12 if end_hour < 7
        end_hour += 12 if end_hour < start_hour && end_hour < 12
        return if start_hour >= end_hour

        [ format("%02d:%02d", start_hour, start_minute), format("%02d:%02d", end_hour, end_minute) ]
      end

      def self.extract(text)
        match = text.to_s.match(PATTERN)
        return [ nil, text ] if match.nil?

        [ parse(text), text.sub(match[0], "") ]
      end
    end

    class TimetableParser
      ROOM_HEADER = /\A(教室\d+|三楼\d+)(?:\s+(\d+))?\z/

      attr_reader :cells

      def initialize(rows)
        @rows = Text.clean_rows(rows)
      end

      def parse
        @cells = []
        title_indices = @rows.each_index.select do |index|
          @rows[index].any? { |value| value.to_s.include?("周六") || value.to_s.include?("周日") }
        end

        title_indices.each_with_index do |title_index, position|
          title = @rows[title_index].find { |value| value.to_s.include?("周六") || value.to_s.include?("周日") }.to_s
          weekday = title.include?("周六") ? "saturday" : "sunday"
          header_index = title_index + 1
          header = @rows[header_index] || []
          room_columns = parse_room_columns(header)
          next if room_columns.empty?

          next_title = title_indices[position + 1] || @rows.size
          (header_index + 1...next_title).each do |row_index|
            row = @rows[row_index] || []
            row_label = normalize(row[0])
            next if row_label.blank?
            next if row_label.include?("午餐") || row_label.include?("中午") || row_label.include?("午休")

            row_range = TimeRange.parse(row_label)
            next if row_range.nil?

            room_columns.each do |column, room|
              raw = normalize(row[column])
              next if raw.blank?
              next if raw.include?("课表")

              @cells << RawCell.new(
                weekday:, cell_ref: cell_ref(row_index, column), room_name: room[:name],
                room_capacity: room[:capacity], raw:, row_start: row_range[0], row_end: row_range[1]
              )
            end
          end
        end
        self
      end

      private
        def parse_room_columns(header)
          header.each_with_index.with_object({}) do |(value, column), result|
            next if column.zero?

            match = normalize(value).match(ROOM_HEADER)
            next if match.nil?

            result[column] = { name: match[1], capacity: match[2]&.to_i }
          end
        end

        def normalize(value)
          value.to_s.gsub("\u00a0", " ").strip
        end

        def cell_ref(row_index, column)
          "#{column_letter(column)}#{row_index + 1}"
        end

        def column_letter(index)
          number = index + 1
          letters = +""
          while number.positive?
            number, remainder = (number - 1).divmod(26)
            letters.prepend((65 + remainder).chr)
          end
          letters
        end
    end

    class UnitBuilder
      attr_reader :splits, :multi_teacher_cells

      def initialize(cells, warnings: [])
        @cells = cells
        @warnings = warnings
        @splits = []
        @multi_teacher_cells = []
      end

      def build
        @cells.flat_map { |cell| units_for(cell) }
      end

      private
        def units_for(cell)
          label, tags, start_time, end_time, time_source = parse_cell(cell)
          return [] if label.blank?

          parts = split_label(label)
          @splits << { cell_ref: cell.cell_ref, raw: cell.raw, parts: } if parts.size > 1
          record_multi_teacher(cell, parts, tags) if tags.size > 1

          parts.each_with_index.flat_map do |part, index|
            parsed = parse_part(part)
            if parsed.nil?
              @warnings << "无法识别班级标签 #{cell.cell_ref} #{part}"
              next []
            end

            primary_tag = tags[index] || tags.first
            secondary_tags = if parts.size == 1
              tags.drop(1)
            else
              []
            end
            @warnings << "班级 #{cell.cell_ref} #{cell.raw} 缺少教师标记" if primary_tag.blank?

            parsed[:grade_levels].map do |grade_level|
              Unit.new(
                weekday: cell.weekday, phase: PHASE_BY_DAY_TYPE.fetch(cell.weekday),
                cell_ref: cell.cell_ref, room_name: cell.room_name, room_capacity: cell.room_capacity,
                grade_level:, subject_name: parsed[:subject_name], genre: parsed[:genre],
                seq_hint: parsed[:seq_hint], teacher_tag: primary_tag, secondary_tags:,
                start_time:, end_time:, time_source:, raw: cell.raw,
                label: part.sub(/\d+\z/, "")
              )
            end
          end
        end

        def parse_cell(cell)
          text = cell.raw.to_s.gsub(/\r?\n/, "").tr("（）", "()")
          time_range, without_time = TimeRange.extract(text)
          time_source = time_range.present? ? "cell" : "row"
          time_range ||= [ cell.row_start, cell.row_end ]

          teacher_match = without_time.match(/\(([^)]*)\)/)
          tags = teacher_match ? teacher_match[1].split(/[\/、,，]/).map(&:strip).reject(&:blank?) : []
          label = teacher_match ? without_time.sub(teacher_match[0], "") : without_time
          [ label.gsub(/\s+/, ""), tags, time_range[0], time_range[1], time_source ]
        end

        def split_label(label)
          return label.split("、").reject(&:blank?) if label.include?("、")

          if (match = label.match(/\A([七八九])([七八九])([数英物化])(.*)\z/))
            rest = "#{match[3]}#{match[4]}"
            return [ "#{match[1]}#{rest}", "#{match[2]}#{rest}" ]
          end

          if (match = label.match(/\A([七八九]+[数英物化])([^\/]+)\/(.+)\z/))
            return [ "#{match[1]}#{match[2]}", "#{match[1]}#{match[3]}" ]
          end

          [ label ]
        end

        def parse_part(part)
          match = part.match(/\A([七八九]+)([数英物化])(.*)\z/)
          return if match.nil?

          grade_chars, subject_char, rest = match.captures
          genre_label = nil
          tail = rest
          if (genre_match = rest.match(/\A(创新|贯通班|提|精|兴|创)(.*)\z/))
            genre_label = genre_match[1]
            tail = genre_match[2]
          end

          {
            grade_levels: grade_chars.chars.map { |char| GRADE_BY_CHAR.fetch(char) },
            subject_name: SUBJECT_BY_CHAR.fetch(subject_char),
            genre: GENRE_BY_LABEL[genre_label],
            seq_hint: tail[/\A(\d+)/, 1]&.to_i
          }
        end

        def record_multi_teacher(cell, parts, tags)
          if parts.size == 1
            @multi_teacher_cells << { cell_ref: cell.cell_ref, raw: cell.raw, primary: tags.first, secondary: tags.drop(1) }
          else
            assignments = parts.each_with_index.map { |part, index| [ part, tags[index] || tags.first ] }
            @multi_teacher_cells << { cell_ref: cell.cell_ref, raw: cell.raw, assignments: }
          end
        end
    end

    class RosterParser
      def initialize(rows)
        @rows = Text.clean_rows(rows)
      end

      def parse
        header_index = @rows.index do |row|
          row.any? { |value| value.to_s.strip == "姓名" } && row.any? { |value| value.to_s.strip == "科目" }
        end
        raise ImportError, "教师任课明细缺少表头" if header_index.nil?

        header = @rows[header_index]
        subheader = @rows[header_index + 1] || []
        subject_column = header.index { |value| value.to_s.strip == "科目" }
        name_column = header.index { |value| value.to_s.strip == "姓名" }
        grade_columns = subheader.each_with_index.filter_map do |value, column|
          [ value.to_s.strip, column ] if GRADE_BY_CHAR.key?(value.to_s.strip)
        end
        genre_columns = subheader.each_with_index.filter_map do |value, column|
          [ ROSTER_GENRE_BY_HEADER[value.to_s.strip], column ] if ROSTER_GENRE_BY_HEADER.key?(value.to_s.strip)
        end

        @rows.drop(header_index + 2).filter_map do |row|
          subject_name = row[subject_column].to_s.strip
          name = row[name_column].to_s.strip
          next if subject_name.blank? || name.blank?

          TeacherRow.new(
            subject_name:, name:,
            grade_levels: grade_columns.select { |_label, column| row[column].to_s.strip.present? }
              .map { |label, _column| GRADE_BY_CHAR.fetch(label) },
            genres: genre_columns.select { |_code, column| row[column].to_s.strip.present? }.map(&:first)
          )
        end
      end
    end

    class TeacherResolver
      def initialize(roster)
        @roster = roster
      end

      def resolve(subject_name, tag)
        tag = tag.to_s.strip
        return [ nil, false, nil ] if tag.blank?

        base_tag = tag.sub(/\A[小大]/, "")
        candidates = @roster.select { |row| row.subject_name == subject_name && row.name.include?(base_tag) }
        if candidates.size == 1
          [ candidates.first.name, false, nil ]
        elsif candidates.size > 1
          index = ALIAS_INDEX[[ subject_name, tag ]]
          chosen = index ? candidates[index] : candidates.first
          detail = index ? "别名 #{tag} → #{chosen.name}" : "别名 #{tag} 命中 #{candidates.map(&:name).join('、')}，取第一个"
          [ chosen.name, false, detail ]
        else
          [ tag, true, "名单无 #{subject_name} #{tag}，作为课表补充教师" ]
        end
      end
    end

    class SeqAllocator
      def initialize(units, warnings: [])
        @units = units
        @warnings = warnings
      end

      def allocate
        used = Hash.new { |hash, key| hash[key] = [] }
        @units.each do |unit|
          hint = unit.seq_hint
          next if hint.nil? || hint.zero?

          key = key_for(unit)
          if hint.to_s.include?("4") || used[key].include?(hint)
            @warnings << "序号冲突 #{unit.cell_ref} #{unit.raw}：显式 #{hint} 改为自动分配"
            unit.seq = nil
          else
            unit.seq = hint
            used[key] << hint
          end
        end

        @units.each do |unit|
          next if unit.seq.present?

          key = key_for(unit)
          candidate = 1
          candidate += 1 while used[key].include?(candidate) || candidate.to_s.include?("4")
          unit.seq = candidate
          used[key] << candidate
        end
      end

      private
        def key_for(unit)
          [ unit.weekday, unit.grade_level, unit.subject_name, unit.genre ]
        end
    end

    class CalendarParser
      def initialize(rows, warnings: [])
        @rows = Text.clean_rows(rows)
        @warnings = warnings
      end

      def parse
        header_index = @rows.index do |row|
          row.any? { |value| value.to_s.include?("周次") } && row.any? { |value| value.to_s.include?("周一") }
        end
        raise ImportError, "周历表缺少周次表头" if header_index.nil?

        header = @rows[header_index]
        week_column = header.index { |value| value.to_s.include?("周次") }
        weekday_columns = WEEKDAY_HEADERS.each_with_object({}) do |(label, key), result|
          column = header.index { |value| value.to_s.include?(label) }
          result[key] = column if column
        end
        note_column = find_note_column(header_index, header)
        @base_year = find_base_year

        weeks = parse_weeks(header_index, week_column, weekday_columns, note_column)
        derive_sessions(weeks)
      end

      private
        def find_note_column(header_index, header)
          @rows.first(header_index + 1).each do |row|
            column = row.index { |value| value.to_s.include?("具体上课日期") }
            return column if column
          end
          header.size - 1
        end

        def find_base_year
          @rows.first(5).each do |row|
            row.each do |value|
              match = value.to_s.match(/(\d{4})年/)
              return match[1].to_i if match
            end
          end
          Date.current.year
        end

        def parse_weeks(header_index, week_column, weekday_columns, note_column)
          @current_year = @base_year
          @current_month = nil
          @last_day = nil
          @rows.drop(header_index + 1).each_with_index.filter_map do |row, offset|
            week = row[week_column].to_s.strip
            next unless week.match?(/\Aw\d+\z/i)

            month_match = row[0].to_s.match(/(\d{1,2})月/)
            if month_match
              month = month_match[1].to_i
              @current_year += 1 if @current_month && month < @current_month
              @current_month = month
              @last_day = nil
            end

            dates = weekday_columns.each_with_object({}) do |(key, column), result|
              date = parse_date_token(row[column].to_s.split(/\r?\n/).first.to_s.strip)
              result[key] = date if date
            end
            WeekRow.new(week:, dates:, note: row[note_column].to_s.strip, row_index: header_index + 1 + offset)
          end
        end

        def parse_date_token(token)
          return if token.blank? || @current_month.nil?

          if (match = token.match(/\A(\d{1,2})\/(\d{1,2})\z/))
            day = match[1].to_i
            month = match[2].to_i
            @current_year += 1 if @current_month && month < @current_month
            @current_month = month
          elsif (match = token.match(/\A(\d{1,2})\z/))
            day = match[1].to_i
            if @last_day && day < @last_day
              @current_month += 1
              if @current_month > 12
                @current_month = 1
                @current_year += 1
              end
            end
          else
            return
          end

          @last_day = day
          Date.new(@current_year, @current_month, day)
        rescue Date::Error
          nil
        end

        def derive_sessions(weeks)
          sessions = {}
          weeks.each do |week|
            note = week.note
            next if note.blank?

            # 真实周历可能是「第3次、第4次（…）」或「第3次、4次（…）」，两种都识别
            seqs = note.scan(/(\d+)次/).flatten.map(&:to_i).uniq
            next if seqs.empty?

            main = note.split("【").first
            if seqs.size >= 2 && main.include?("周六班级") && main.include?("周日班级")
              assign_special_sessions(sessions, week, note, seqs)
              next
            end

            hint = if main.include?("周六班级")
              "saturday"
            elsif main.include?("周日班级")
              "sunday"
            end
            explicit = parse_note_date(note)
            seqs.each do |seq|
              assign_note_session(sessions, week, seq, hint, explicit, note)
            end
          end

          sessions.values.sort_by { |session| [ session.seq, session.day_type == "saturday" ? 0 : 1 ] }
        end

        def assign_special_sessions(sessions, week, note, seqs)
          month = note[/(\d{1,2})月/, 1]&.to_i
          return if month.nil?

          content = note.split(/[（(]/).last
          sat_part, sun_part = content.split(/[，,]/)
          sat_days = sat_part.to_s.scan(/(\d{1,2})日/).flatten.map(&:to_i)
          sun_days = sun_part.to_s.scan(/(\d{1,2})日/).flatten.map(&:to_i)
          return if sat_days.size < seqs.size || sun_days.size < seqs.size

          year = month >= 8 ? @base_year : @base_year + 1
          seqs.each_with_index do |seq, index|
            assign(sessions, seq, "saturday", Date.new(year, month, sat_days[index]), "K列特例", "国庆假期调课")
            assign(sessions, seq, "sunday", Date.new(year, month, sun_days[index]), "K列特例", "国庆假期调课")
          end
        rescue Date::Error
          @warnings << "周历 #{week.week} 的调课日期无法解析：#{note}"
        end

        def assign_note_session(sessions, week, seq, hint, explicit, note)
          if explicit && hint == "saturday"
            if explicit == week.dates[:saturday]
              assign(sessions, seq, "saturday", explicit, "K列", note)
            else
              fallback = week.dates[:saturday]
              assign(sessions, seq, "saturday", fallback, "周次表", "K列 #{format_date(explicit)} 与周次 #{format_date(fallback)} 不一致，按周次")
            end
          elsif explicit && hint == "sunday"
            if explicit == week.dates[:sunday]
              assign(sessions, seq, "sunday", explicit, "K列", note)
            else
              fallback = week.dates[:sunday]
              assign(sessions, seq, "sunday", fallback, "周次表", "K列 #{format_date(explicit)} 与周次 #{format_date(fallback)} 不一致，按周次")
            end
          elsif explicit && explicit == week.dates[:saturday]
            assign(sessions, seq, "saturday", explicit, "K列", note)
            assign(sessions, seq, "sunday", explicit + 1.day, "K列+周日次日", "周日按周六次日")
          else
            fallback_sat = week.dates[:saturday]
            fallback_sun = week.dates[:sunday]
            conflict = explicit ? "K列 #{format_date(explicit)} 与周次不一致，按周次" : "K列未给出日期，按周次"
            assign(sessions, seq, "saturday", fallback_sat, "周次表", conflict)
            assign(sessions, seq, "sunday", fallback_sun, "周次表", conflict)
          end
        end

        def assign(sessions, seq, day_type, date, source, note)
          return if date.nil?

          key = [ seq, day_type ]
          if sessions[key] && sessions[key].date != date
            @warnings << "校历第#{seq}次#{day_type == 'saturday' ? '周六' : '周日'}日期冲突：#{sessions[key].date} / #{date}，保留前者"
            return
          end

          sessions[key] ||= Session.new(seq:, day_type:, date:, source:, note:)
        end

        def parse_note_date(note)
          match = note.match(/(\d{1,2})月(\d{1,2})日/)
          return if match.nil?

          month = match[1].to_i
          day = match[2].to_i
          year = month >= 8 ? @base_year : @base_year + 1
          Date.new(year, month, day)
        rescue Date::Error
          nil
        end

        def format_date(date)
          date ? date.strftime("%Y-%m-%d") : "空"
        end
    end

    class Persister
      def initialize(campuse:, semester:, plan:, logger: Rails.logger)
        @campuse = campuse
        @semester = semester
        @plan = plan
        @logger = logger
        @teachers = {}
        @time_slots = {}
        @classrooms = {}
        @klasses = []
      end

      def call
        @klasses = []
        @unmatched_time_slots = []
        ActiveRecord::Base.transaction do
          replace_classes!
          StudentFiller.purge_imported!(@campuse)
          replace_calendar!
          sync_grade_subject_times!
          upsert_time_slots!
          upsert_classrooms!
          upsert_teachers!
          create_classes!
        end
        persisted_stats
      end

      private
        # 关联上的 destroy_all 会使用已加载的目标缓存，重复调用时清不干净，这里按外键直接查询
        def replace_classes!
          SemesterKlass.where(semester_id: @semester.id).destroy_all
        end

        def replace_calendar!
          SemesterCalendarEntry.where(semester_id: @semester.id).destroy_all
          @plan.sessions.each do |session|
            SemesterCalendarEntry.create!(semester: @semester, seq: session.seq, day_type: session.day_type, date: session.date)
          end
        end

        def sync_grade_subject_times!
          GradeSubject.where(campuse: @campuse, semester: @semester).update_all(times: CLASS_TIMES)
        end

        # 基准 11 条 + 课表解析时段按（开始, 结束）精确去重合并；同一时间对只建一条，可重复执行
        def upsert_time_slots!
          parsed = @plan.units.filter_map do |unit|
            next if unit.start_time.blank? || unit.end_time.blank?

            [ unit.start_time, unit.end_time ]
          end.uniq
          merged = (BASE_TIME_SLOTS + parsed).uniq

          merged.each do |start_time, end_time|
            slot = @campuse.time_slots.find_or_initialize_by(start_time:, end_time:)
            slot.save!
            @time_slots[[ start_time, end_time ]] = slot
          end

          @time_slots_summary = {
            parsed: parsed.size,
            base: BASE_TIME_SLOTS.size,
            merged: merged.size,
            overlap: (parsed & BASE_TIME_SLOTS).sort,
            added: (parsed - BASE_TIME_SLOTS).sort,
            base_only: (BASE_TIME_SLOTS - parsed).sort
          }
        end

        def upsert_classrooms!
          @plan.units.group_by(&:room_name).each do |name, units|
            capacity = units.map(&:room_capacity).compact.first
            classroom = @campuse.classrooms.find_or_initialize_by(name:)
            classroom.capacity = capacity if capacity.present?
            classroom.save!
            @classrooms[name] = classroom
          end
        end

        def upsert_teachers!
          @plan.teachers.each do |spec|
            subject = @campuse.subjects.find_by(name: spec.subject_name)
            raise ImportError, "校区未开设科目 #{spec.subject_name}" if subject.nil?

            grade_ids = spec.grade_levels.map do |level|
              grade = @campuse.grades.find_by(level:)
              raise ImportError, "校区缺少 #{level} 年级" if grade.nil?

              grade.id
            end
            teacher = @campuse.teachers.find_or_initialize_by(subject:, name: spec.name)
            teacher.grade_ids = grade_ids
            teacher.genre_ids = spec.genres
            teacher.archived_at = nil
            teacher.save!
            @teachers[[ spec.subject_name, spec.name ]] = teacher
          end
        end

        def create_classes!
          @plan.units.each do |unit|
            subject = @campuse.subjects.find_by(name: unit.subject_name)
            grade = @campuse.grades.find_by(level: unit.grade_level)
            teacher = @teachers[[ unit.subject_name, unit.teacher_name ]]
            time_slot = @time_slots[[ unit.start_time, unit.end_time ]]
            classroom = @classrooms[unit.room_name]
            # 时间对不在合并字典内（如单元格时间缺失）时不猜测，班级保留为未设置时段并在报告列出
            @unmatched_time_slots << { cell_ref: unit.cell_ref, raw: unit.raw } if time_slot.nil?
            raise ImportError, "班级 #{unit.cell_ref} 映射不完整" if [ subject, grade, teacher, classroom ].any?(&:nil?)

            klass = SemesterKlass.create!(
              campuse: @campuse, semester: @semester, grade:, subject:, teacher:,
              genre: unit.genre, seq: unit.seq, times: CLASS_TIMES, phase: unit.phase,
              day_type: unit.weekday, time_slot:, classroom:
            )
            apply_course_dates!(klass, unit.weekday)
            # 每班补足 10-20 名确定性合成学员，保证重建后无空班且可重复导入
            StudentFiller.fill!(klass, remark: StudentFiller::IMPORT_REMARK)
            @klasses << klass
          end
        end

        def apply_course_dates!(klass, day_type)
          dates = @semester.calendar_dates_for(day_type)
          klass.courses.each do |course|
            date = dates[course.seq]
            course.update_column(:start_date, date) if date && date <= Date.current
          end
        end

        def persisted_stats
          class_ids = @klasses.map(&:id)
          courses = Course.where(semester_klass_id: class_ids)
          started = courses.where.not(start_date: nil).count
          student_sizes = @klasses.map { |klass| klass.klass_students.active.count }
          student_grade_counts = @klasses.group_by { |klass| klass.grade.level }
            .transform_values { |list| list.sum { |klass| klass.klass_students.active.count } }
          {
            classes: class_ids.size,
            courses: courses.count,
            started_courses: started,
            planned_courses: courses.count - started,
            calendar_entries: @semester.semester_calendar_entries.count,
            saturday_sessions: @semester.semester_calendar_entries.where(day_type: "saturday").count,
            sunday_sessions: @semester.semester_calendar_entries.where(day_type: "sunday").count,
            students: student_sizes.sum,
            student_min: student_sizes.min,
            student_max: student_sizes.max,
            student_grade_counts:,
            attendances: Attendance.joins(:course).where(courses: { semester_klass_id: class_ids }).count,
            real_time_slots: @time_slots.size,
            real_classrooms: @classrooms.size,
            time_slots_parsed: @time_slots_summary[:parsed],
            time_slots_base: @time_slots_summary[:base],
            time_slots_overlap: @time_slots_summary[:overlap],
            time_slots_added: @time_slots_summary[:added],
            time_slots_base_only: @time_slots_summary[:base_only],
            unmatched_time_slots: @unmatched_time_slots
          }
        end
    end
  end
end
