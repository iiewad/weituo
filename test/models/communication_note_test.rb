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
    assert_equal "成绩波动大", note.score_label
  end

  test "score labels follow the evaluation standard" do
    labels = (0..5).map { |score| build_note(score: score).score_label }
    assert_equal [ "不需要预警", "整体问题大", "久学不进步，退步", "固定后进生", "成绩波动大", "持续关注" ], labels
    assert_equal "进行中", build_note(score: nil).score_label
  end

  test "requires at least one section and happened_at" do
    note = build_note(student_issue: "", parent_feedback: "", school_plan: "", happened_at: nil)
    assert_not note.valid?
    assert_includes note.errors[:base], "学生问题、家长反馈、学校处理方案至少填写一项"
    assert_not_empty note.errors[:happened_at]
  end

  test "default happened_at uses the Beijing wall clock" do
    travel_to Time.utc(2026, 12, 10, 3, 0, 0) do
      assert_equal Time.utc(2026, 12, 10, 11, 0, 0), CommunicationNote.default_happened_at
    end
  end

  test "allows a blank score for an in-progress note" do
    note = CommunicationNote.new(
      student: @student, campuse: @campuse, semester: @semester, author: @author,
      happened_at: Time.current, channel: "wechat", student_issue: "作业完成率下降"
    )
    assert_nil note.score
    assert_equal "进行中", note.score_label
    assert_not note.score_locked?

    blank = build_note(score: "")
    assert blank.valid?
    assert_nil blank.score
    assert_equal "进行中", blank.score_label
  end

  test "accepts a note with only one section filled" do
    assert build_note(student_issue: "只有学生问题", parent_feedback: "", school_plan: "").valid?
    assert build_note(student_issue: "", parent_feedback: "只有家长反馈", school_plan: "").valid?
    assert build_note(student_issue: "", parent_feedback: "", school_plan: "只有学校方案").valid?
  end

  test "treats whitespace-only sections as blank" do
    note = build_note(student_issue: "  ", parent_feedback: "", school_plan: "")
    assert_not note.valid?
    assert_includes note.errors[:base], "学生问题、家长反馈、学校处理方案至少填写一项"
  end

  test "rejects score outside 0 to 5" do
    [ -1, 6 ].each do |score|
      note = build_note(score: score)
      assert_not note.valid?
      assert_not_empty note.errors[:score]
    end
  end

  test "warning only for scores at or below two" do
    assert_not build_note(score: 0).warning?
    assert build_note(score: 1).warning?
    assert build_note(score: 2).warning?
    assert_not build_note(score: 3).warning?
  end

  test "any filled score locks the note while a blank score stays editable" do
    assert_not build_note(score: nil).score_locked?
    (0..5).each do |score|
      assert build_note(score: score).score_locked?
    end
  end

  test "accepts an exam record belonging to the student" do
    note = build_note(exam_record: exam_records(:record_1))
    assert note.valid?
  end

  test "rejects an exam record from another student" do
    note = build_note(student: students(:student_7_2), exam_record: exam_records(:record_1))
    assert_not note.valid?
    assert_includes note.errors[:exam_record], "不属于该学员"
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
        student_issue: "作业完成率下降",
        parent_feedback: "家长希望多督促",
        school_plan: "课后单独辅导并每日打卡",
        score: 4
      )
      attributes.each { |key, value| note.assign_attributes(key => value) }
      note
    end
end
