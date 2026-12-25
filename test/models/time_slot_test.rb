require "test_helper"

class TimeSlotTest < ActiveSupport::TestCase
  test "start and end times are required" do
    time_slot = TimeSlot.new(campuse: campuses(:campuse_1))

    assert_not time_slot.valid?
    assert_not_empty time_slot.errors[:start_time]
    assert_not_empty time_slot.errors[:end_time]
  end

  test "end time must be after start time" do
    time_slot = TimeSlot.new(campuse: campuses(:campuse_1), start_time: "10:00", end_time: "10:00")
    assert_not time_slot.valid?
    assert_includes time_slot.errors[:end_time], "必须晚于开始时间"

    time_slot.end_time = "09:00"
    assert_not time_slot.valid?
    assert_includes time_slot.errors[:end_time], "必须晚于开始时间"
  end

  test "the same range is unique within the campus" do
    duplicate = TimeSlot.new(
      campuse: campuses(:campuse_1),
      start_time: time_slots(:one).start_time,
      end_time: time_slots(:one).end_time
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:start_time], "在当前校区已存在"
  end

  test "the same range is allowed on another campus" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")

    assert TimeSlot.create!(campuse: other_campuse, start_time: "08:00", end_time: "09:30")
  end

  test "same start with a different end is allowed" do
    assert TimeSlot.create!(campuse: campuses(:campuse_1), start_time: "08:00", end_time: "10:00")
  end

  test "add_by_text creates slots from pasted lines" do
    created, skipped = TimeSlot.add_by_text(campuses(:campuse_1).id, "7:30-10:00\n7:50～10:20\n10:00至12:30")

    assert_equal [ 3, 0 ], [ created, skipped ]
    assert TimeSlot.exists?(campuse: campuses(:campuse_1), start_time: "07:30", end_time: "10:00")
  end

  test "add_by_text skips invalid, inverted, duplicate, and blank lines" do
    created, skipped = TimeSlot.add_by_text(campuses(:campuse_1).id, "8:00-9:30\n10:00-9:00\nabc\n\n13:00-14:00")

    assert_equal [ 1, 3 ], [ created, skipped ]
    assert TimeSlot.exists?(campuse: campuses(:campuse_1), start_time: "13:00", end_time: "14:00")
  end

  test "makeup_at combines date with the campus time slot start" do
    makeup_at = TimeSlot.makeup_at("2026-12-25", time_slots(:two).id, campuse_id: campuses(:campuse_1).id)

    assert_equal "2026-12-25 10:00", makeup_at.strftime("%Y-%m-%d %H:%M")
  end

  test "makeup_at returns nil for missing or invalid inputs" do
    assert_nil TimeSlot.makeup_at("", time_slots(:one).id, campuse_id: campuses(:campuse_1).id)
    assert_nil TimeSlot.makeup_at("2026-12-25", "", campuse_id: campuses(:campuse_1).id)
    assert_nil TimeSlot.makeup_at("not-a-date", time_slots(:one).id, campuse_id: campuses(:campuse_1).id)
    assert_nil TimeSlot.makeup_at("2026-12-25", 0, campuse_id: campuses(:campuse_1).id)
  end

  test "makeup_at rejects a time slot from another campus" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    other_slot = TimeSlot.create!(campuse: other_campuse, start_time: "18:00", end_time: "19:30")

    assert_nil TimeSlot.makeup_at("2026-12-25", other_slot.id, campuse_id: campuses(:campuse_1).id)
  end

  test "cannot be destroyed while used as a class default" do
    time_slot = time_slots(:one)
    semester_klasses(:sk_math_3).update!(time_slot: time_slot)

    assert_not time_slot.destroy
    assert_includes time_slot.errors.full_messages, "该时段已被班级或课次使用，请先更换时段"
    assert TimeSlot.exists?(time_slot.id)
  end

  test "cannot be destroyed while used as a course override" do
    time_slot = time_slots(:two)
    courses(:sk_1_course_1).update!(time_slot: time_slot)

    assert_not time_slot.destroy
    assert_includes time_slot.errors.full_messages, "该时段已被班级或课次使用，请先更换时段"
    assert TimeSlot.exists?(time_slot.id)
  end
end
