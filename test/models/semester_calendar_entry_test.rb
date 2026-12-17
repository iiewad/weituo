require "test_helper"

class SemesterCalendarEntryTest < ActiveSupport::TestCase
  test "weekend semester accepts saturday and sunday but not phase types" do
    semester = semesters(:semester_current)

    assert semester.semester_calendar_entries.create(seq: 5, day_type: "saturday", date: Date.new(2026, 10, 3)).persisted?
    assert semester.semester_calendar_entries.create(seq: 5, day_type: "sunday", date: Date.new(2026, 10, 4)).persisted?

    entry = semester.semester_calendar_entries.new(seq: 6, day_type: "phase1", date: Date.new(2026, 10, 10))
    assert_not entry.valid?
    assert_includes entry.errors[:day_type], "周末学期只能保存周六班 / 周日班日期"
  end

  test "daily semester only accepts phase day types" do
    semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "2027 寒假学期", seq: 9, calendar_type: "daily"
    )

    entry = semester.semester_calendar_entries.new(seq: 1, day_type: "saturday", date: Date.new(2027, 1, 20))
    assert_not entry.valid?
    assert_includes entry.errors[:day_type], "按天学期只能保存一期 / 二期日期"

    assert semester.semester_calendar_entries.create!(seq: 1, day_type: "phase1", date: Date.new(2027, 1, 20))
    assert semester.semester_calendar_entries.create!(seq: 1, day_type: "phase2", date: Date.new(2027, 2, 20))
  end

  test "seq is unique per semester and day type while dates may repeat" do
    semester = semesters(:semester_current)
    duplicate = semester.semester_calendar_entries.create(seq: 1, day_type: "saturday", date: Date.new(2026, 9, 5))

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:seq], "该次的日期已存在"

    # 用户要求按表原样录入：不同「次」允许落在同一天
    assert semester.semester_calendar_entries.create(seq: 4, day_type: "saturday", date: Date.new(2026, 9, 19)).persisted?
    assert semester.semester_calendar_entries.create(seq: 5, day_type: "saturday", date: Date.new(2026, 9, 19)).persisted?
  end

  test "seq must be a positive integer and date is required" do
    entry = semesters(:semester_current).semester_calendar_entries.new(seq: 0, day_type: "saturday")

    assert_not entry.valid?
    assert entry.errors[:seq].any?
    assert entry.errors[:date].any?
  end
end
