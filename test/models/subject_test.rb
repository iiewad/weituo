require "test_helper"

class SubjectTest < ActiveSupport::TestCase
  test "has teachers" do
    assert_includes subjects(:math).teachers, teachers(:math_teacher_1)
  end

  test "ordered sorts by position then code" do
    other = Subject.create!(campuse: campuses(:campuse_1), code: "AAA", name: "语文", position: 1)
    subjects(:math).update!(position: 2)
    subjects(:eng).update!(position: 1)

    assert_equal [ other, subjects(:eng), subjects(:math) ], Subject.where(campuse_id: campuses(:campuse_1).id).ordered.to_a
  end

  test "position defaults to zero and must be non negative" do
    subject = Subject.new(campuse: campuses(:campuse_1), code: "BIO", name: "生物")
    assert_equal 0, subject.position

    subject.position = -1
    assert_not subject.valid?
    assert subject.errors[:position].any?
  end
end
