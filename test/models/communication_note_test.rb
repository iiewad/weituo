require "test_helper"

class CommunicationNoteTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @semester = semesters(:semester_current)
    @student = students(:student_7_1)
    @author = users(:one)
  end

  test "valid note with all attributes" do
    note = build_note
    assert note.valid?
    assert_equal "微信", note.channel_label
  end

  test "requires summary and happened_at" do
    note = build_note(summary: "", happened_at: nil)
    assert_not note.valid?
    assert_not_empty note.errors[:summary]
    assert_not_empty note.errors[:happened_at]
  end

  test "rejects invalid channel" do
    note = build_note(channel: "sms")
    assert_not note.valid?
    assert_not_empty note.errors[:channel]
  end

  test "rejects happened_at too far in the future" do
    note = build_note(happened_at: 2.days.from_now)
    assert_not note.valid?
    assert_includes note.errors[:happened_at], "不能晚于明天"
  end

  test "rejects guardian from another student" do
    other_guardian = Guardian.create!(student: students(:student_7_2), name: "别的家长", phone: "13900000000")
    note = build_note(guardian: other_guardian)
    assert_not note.valid?
    assert_includes note.errors[:guardian], "不属于该学员"
  end

  test "accepts own guardian" do
    guardian = Guardian.create!(student: @student, name: "家长", phone: "13800000000")
    note = build_note(guardian: guardian)
    assert note.valid?
  end

  private
    def build_note(attributes = {})
      note = CommunicationNote.new(
        student: @student,
        campuse: @campuse,
        semester: @semester,
        author: @author,
        happened_at: Time.current,
        channel: "wechat",
        summary: "沟通了本月学习情况"
      )
      attributes.each { |key, value| note.assign_attributes(key => value) }
      note
    end
end
