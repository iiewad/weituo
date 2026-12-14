require "test_helper"

class SeedImporter::RealAutumnParserTest < ActiveSupport::TestCase
  Importer = SeedImporter::RealAutumn

  test "Text.clean 去掉 Roo 富文本 HTML 与 nbsp" do
    assert_equal "教室1  33", Importer::Text.clean("<html>教室1<b>  </b><b>33</b></html>")
    assert_equal "七数精2", Importer::Text.clean("<html>七数精2<b></b></html>")
    assert_equal "七英提 甲", Importer::Text.clean("<p>七英提&nbsp;甲</p>")
  end

  test "TimeRange 支持全角、点号、下午推断与非法区间" do
    assert_equal [ "08:30", "10:00" ], Importer::TimeRange.parse("08:30-10:00")
    assert_equal [ "13:30", "15:00" ], Importer::TimeRange.parse("1:30-3:00")
    assert_equal [ "11:30", "12:30" ], Importer::TimeRange.parse("11：30-12.：30")
    assert_equal [ "15:10", "16:40" ], Importer::TimeRange.parse("3.10-4.40")
    assert_equal [ "16:00", "18:00" ], Importer::TimeRange.parse("4-6")
    assert_nil Importer::TimeRange.parse("午餐")
    assert_nil Importer::TimeRange.parse("10:00-10:00")
  end

  test "TimeRange.extract 剥离单元格内时间并保留标签" do
    range, rest = Importer::TimeRange.extract("九物（林）4-5点")

    assert_equal [ "16:00", "17:00" ], range
    assert_equal "九物（林）点", rest
  end

  test "TimetableParser 解析富文本表头与行时段" do
    rows = [
      [ "2026秋季周六课表" ],
      [ "时段", "教室1", "<html>教室2<b> </b><b>30</b></html>", "三楼1" ],
      [ "08:30-10:00", "<html>七数提1（甲）<b></b></html>", "八英精2（乙）", "九物（丙）4-5" ],
      [ "午餐", "", "", "" ],
      [ "13:30-15:00", "七数精1（甲）", "", "" ]
    ]

    cells = Importer::TimetableParser.new(rows).parse.cells

    assert_equal 4, cells.size
    first = cells.find { |cell| cell.cell_ref == "B3" }
    assert_equal "saturday", first.weekday
    assert_equal "教室1", first.room_name
    assert_nil first.room_capacity
    assert_equal "七数提1（甲）", first.raw
    assert_equal [ "08:30", "10:00" ], [ first.row_start, first.row_end ]

    second = cells.find { |cell| cell.cell_ref == "C3" }
    assert_equal "教室2", second.room_name
    assert_equal 30, second.room_capacity

    third = cells.find { |cell| cell.cell_ref == "D3" }
    assert_equal "三楼1", third.room_name
    assert_equal "九物（丙）4-5", third.raw

    assert cells.none? { |cell| cell.cell_ref == "B4" }, "午餐行不应产生单元格"
  end

  test "UnitBuilder 拆分同格多班、跨年级与多教师标记" do
    cells = [
      raw_cell("N11", "八数提、八物提（黄、慧）4-6"),
      raw_cell("N18", "七英提/精（魏）9-10"),
      raw_cell("J25", "八物创新5-6.30（李/汪）")
    ]

    builder = Importer::UnitBuilder.new(cells)
    units = builder.build

    assert_equal 5, units.size
    assert_equal [ "数学", "物理", "英语", "英语", "物理" ], units.map(&:subject_name)
    assert_equal [ "TG", "TG", "TG", "JY", "XZ" ], units.map(&:genre)
    assert_equal [ "黄", "慧", "魏", "魏", "李" ], units.map(&:teacher_tag)

    split_cell = units.find { |unit| unit.cell_ref == "N11" && unit.subject_name == "数学" }
    assert_equal [ "16:00", "18:00" ], [ split_cell.start_time, split_cell.end_time ]
    assert_equal "cell", split_cell.time_source

    assert_equal 2, builder.splits.size
    assert_equal [ "八数提", "八物提" ], builder.splits.first[:parts]

    assignment = builder.multi_teacher_cells.find { |cell| cell[:cell_ref] == "N11" }
    assert_equal [ [ "八数提", "黄" ], [ "八物提", "慧" ] ], assignment[:assignments]

    multi = builder.multi_teacher_cells.find { |cell| cell[:cell_ref] == "J25" }
    assert_equal "李", multi[:primary]
    assert_equal [ "汪" ], multi[:secondary]
  end

  test "RosterParser 读取年级与班型授权列" do
    rows = [
      [ "教师任课情况明细" ],
      [ "序号", "姓名", "科目", nil, nil, nil, nil, nil ],
      [ nil, nil, nil, "七", "八", "九", "提高", "精英" ],
      [ "1", "王", "数学", "1", "", "", "1", "1" ],
      [ "2", "赵", "英语", "", "1", "", "", "1" ]
    ]

    rows_parsed = Importer::RosterParser.new(rows).parse

    assert_equal 2, rows_parsed.size
    assert_equal [ 7 ], rows_parsed.first.grade_levels
    assert_equal %w[TG JY], rows_parsed.first.genres
    assert_equal [ 8 ], rows_parsed.second.grade_levels
    assert_equal [ "JY" ], rows_parsed.second.genres
  end

  test "RosterParser 缺少表头时报错" do
    assert_raises(Importer::ImportError) do
      Importer::RosterParser.new([ [ "随便" ] ]).parse
    end
  end

  test "TeacherResolver 支持包含匹配、同名取首个与课表补充" do
    roster = [
      Importer::TeacherRow.new(subject_name: "数学", name: "王小明", grade_levels: [ 7 ], genres: [ "TG" ]),
      Importer::TeacherRow.new(subject_name: "数学", name: "王大力", grade_levels: [ 8 ], genres: [ "JY" ]),
      Importer::TeacherRow.new(subject_name: "物理", name: "慧", grade_levels: [ 8 ], genres: [ "TG" ])
    ]
    resolver = Importer::TeacherResolver.new(roster)

    assert_equal [ "王小明", false, nil ], resolver.resolve("数学", "小明")
    assert_equal [ "慧", false, nil ], resolver.resolve("物理", "慧")

    name, supplement, note = resolver.resolve("数学", "王")
    assert_equal "王小明", name
    assert_equal false, supplement
    assert_includes note, "取第一个"

    name, supplement, note = resolver.resolve("物理", "芳")
    assert_equal "芳", name
    assert_equal true, supplement
    assert_includes note, "课表补充"

    assert_equal [ nil, false, nil ], resolver.resolve("数学", "")
  end

  test "SeqAllocator 保留显式序号并跳过含 4 的序号" do
    units = [
      bare_unit(hint: nil),
      bare_unit(hint: nil),
      bare_unit(hint: nil),
      bare_unit(hint: nil),
      bare_unit(hint: 2)
    ]
    warnings = []

    Importer::SeqAllocator.new(units, warnings:).allocate

    assert_equal [ 1, 2, 3, 5, 6 ], units.map(&:seq).sort
    assert_empty warnings
  end

  test "SeqAllocator 显式序号含 4 或重复时改为自动分配" do
    units = [ bare_unit(hint: 4), bare_unit(hint: 2), bare_unit(hint: 2) ]
    warnings = []

    Importer::SeqAllocator.new(units, warnings:).allocate

    assert_equal [ 1, 2, 3 ], units.map(&:seq).sort
    assert_equal 2, warnings.count { |warning| warning.include?("序号冲突") }
  end

  test "CalendarParser 推导 K 列、周日次日、国庆调课与周次表回退" do
    rows = calendar_rows
    warnings = []

    sessions = Importer::CalendarParser.new(rows, warnings:).parse
    by_key = sessions.index_by { |session| [ session.seq, session.day_type ] }

    assert_equal 10, sessions.size

    assert_equal Date.new(2026, 9, 12), by_key[[ 1, "saturday" ]].date
    assert_equal "K列", by_key[[ 1, "saturday" ]].source
    assert_equal Date.new(2026, 9, 13), by_key[[ 1, "sunday" ]].date
    assert_equal "K列+周日次日", by_key[[ 1, "sunday" ]].source

    assert_equal Date.new(2026, 9, 19), by_key[[ 2, "saturday" ]].date
    assert_equal Date.new(2026, 9, 27), by_key[[ 2, "sunday" ]].date

    assert_equal Date.new(2026, 10, 1), by_key[[ 3, "saturday" ]].date
    assert_equal Date.new(2026, 10, 3), by_key[[ 3, "sunday" ]].date
    assert_equal Date.new(2026, 10, 2), by_key[[ 4, "saturday" ]].date
    assert_equal Date.new(2026, 10, 4), by_key[[ 4, "sunday" ]].date

    assert_equal Date.new(2026, 10, 10), by_key[[ 5, "saturday" ]].date
    assert_equal "周次表", by_key[[ 5, "saturday" ]].source
    assert_includes by_key[[ 5, "saturday" ]].note, "不一致"
    assert_equal Date.new(2026, 10, 11), by_key[[ 5, "sunday" ]].date
  end

  test "CalendarParser 缺少周次表头时报错" do
    assert_raises(Importer::ImportError) do
      Importer::CalendarParser.new([ [ "随便" ] ]).parse
    end
  end

  private
    def raw_cell(cell_ref, raw, row_start: "16:00", row_end: "18:00", weekday: "saturday",
                 room_name: "教室1", room_capacity: nil)
      Importer::RawCell.new(
        weekday:, cell_ref:, room_name:, room_capacity:, raw:,
        row_start:, row_end:
      )
    end

    def bare_unit(hint:)
      Importer::Unit.new(
        weekday: "saturday", phase: 1, cell_ref: "B3", room_name: "教室1", room_capacity: nil,
        grade_level: 7, subject_name: "数学", genre: "TG", seq: nil, seq_hint: hint,
        teacher_tag: "甲", teacher_name: "甲", secondary_tags: [], supplement_teacher: false,
        start_time: "08:30", end_time: "10:00", time_source: "row", raw: "七数提（甲）"
      )
    end

    def calendar_rows
      [
        [ "2026年秋季学期周历表" ],
        [ "", "周次", "周一", "周二", "周三", "周四", "周五", "周六", "周日", "具体上课日期" ],
        [ "8月", "w1", "31/8", "1/9", "2/9", "3/9", "4/9", "5/9", "6/9", "" ],
        [ "", "w2", "7/9", "8/9", "9/9", "10/9", "11/9", "12/9", "13/9", "第1次（9月12日）" ],
        [ "", "w3", "14/9", "15/9", "16/9", "17/9", "18/9", "19/9", "20/9",
         "第2次（9月19日），周六班级上课【周日班级不上课】" ],
        [ "", "w4", "21/9", "22/9", "23/9", "24/9", "25/9", "26/9", "27/9",
         "第2次（9月27日），周日班级上课【周六班级不上课】" ],
        [ "", "w5", "28/9", "29/9", "30/9", "1/10", "2/10", "3/10", "4/10",
         "第3次、第4次（10月1日、2日周六班级，3日、4日周日班级）" ],
        [ "", "w6", "5/10", "6/10", "7/10", "8/10", "9/10", "10/10", "11/10",
         "第5次（10月17日）" ]
      ]
    end
end
