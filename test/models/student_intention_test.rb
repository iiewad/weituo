require "test_helper"

# 阶段 5 P1：下学期续报意向模型——枚举口径、唯一键（学员×目标学期×科目）。
class StudentIntentionTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @current = semesters(:semester_current)
    @next = semesters(:semester_next)
    @student = students(:student_7_1)
    @subject = subjects(:math)
  end

  test "意向取值与展示名" do
    assert_equal %w[pending continue discontinue], StudentIntention::INTENTIONS.keys
    assert_equal "续报", StudentIntention.intention_label("continue")
    assert_equal "不续报", StudentIntention.intention_label("discontinue")
    assert_equal "待定", StudentIntention.intention_label("unknown")
  end

  test "非法意向值校验失败" do
    record = build_intention(intention: "maybe")
    assert_not record.valid?
    assert record.errors[:intention].any?
  end

  test "学员×目标学期×科目唯一" do
    create_intention
    duplicate = build_intention(intention: "discontinue")
    assert_not duplicate.valid?
    assert_includes duplicate.errors.map(&:message), "该学员下学期同科目意向已存在"
  end

  test "不同科目或不同目标学期可并存" do
    create_intention
    assert build_intention(subject: subjects(:eng), intention: "discontinue").save
    far = Semester.create!(campuse: @campuse, name: "更晚学期", seq: 9, calendar_type: "weekend")
    other = StudentIntention.new(student: @student, campuse: @campuse, source_semester: @current,
      target_semester: far, subject: @subject, intention: "pending")
    assert other.save
  end

  private
    def create_intention(**attrs)
      build_intention(**attrs).tap(&:save!)
    end

    def build_intention(**attrs)
      StudentIntention.new({
        student: @student, campuse: @campuse, source_semester: @current,
        target_semester: @next, subject: @subject, intention: "continue"
      }.merge(attrs))
    end
end
