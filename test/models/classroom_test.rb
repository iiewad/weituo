require "test_helper"

class ClassroomTest < ActiveSupport::TestCase
  test "name is required and unique within the campus" do
    classroom = Classroom.new(campuse: campuses(:campuse_1), name: "")
    assert_not classroom.valid?
    assert_not_empty classroom.errors[:name]

    Classroom.create!(campuse: campuses(:campuse_1), name: "C303")
    duplicate = Classroom.new(campuse: campuses(:campuse_1), name: "C303")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:name], "在当前校区已存在"
  end

  test "same name is allowed on another campus" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")

    assert Classroom.create!(campuse: campuses(:campuse_1), name: "D404")
    assert Classroom.create!(campuse: other_campuse, name: "D404")
  end

  test "capacity must be a positive integer when present" do
    assert Classroom.new(campuse: campuses(:campuse_1), name: "E505", capacity: nil).valid?
    assert_not Classroom.new(campuse: campuses(:campuse_1), name: "E505", capacity: 0).valid?
  end

  test "add_by_text creates classrooms with and without capacity" do
    created, skipped = Classroom.add_by_text(
      campuses(:campuse_1).id, "C301\nC302,25\nC303，35\nC304\t40"
    )

    assert_equal [ 4, 0 ], [ created, skipped ]
    assert_nil Classroom.find_by!(campuse: campuses(:campuse_1), name: "C301").capacity
    assert_equal 25, Classroom.find_by!(campuse: campuses(:campuse_1), name: "C302").capacity
    assert_equal 35, Classroom.find_by!(campuse: campuses(:campuse_1), name: "C303").capacity
    assert_equal 40, Classroom.find_by!(campuse: campuses(:campuse_1), name: "C304").capacity
  end

  test "add_by_text skips blank, header, invalid capacity, and duplicate lines" do
    created, skipped = Classroom.add_by_text(
      campuses(:campuse_1).id, "教室名称,容量\n\nA101\nC305,abc\nC306,0\nC307"
    )

    assert_equal [ 1, 3 ], [ created, skipped ]
    assert Classroom.exists?(campuse: campuses(:campuse_1), name: "C307")
  end

  test "cannot be destroyed while used as a class default" do
    classroom = classrooms(:one)
    semester_klasses(:sk_math_3).update!(classroom: classroom)

    assert_not classroom.destroy
    assert_includes classroom.errors.full_messages, "该教室已被班级或课次使用，请先更换教室"
    assert Classroom.exists?(classroom.id)
  end

  test "cannot be destroyed while used as a course override" do
    classroom = classrooms(:two)
    courses(:sk_1_course_1).update!(classroom: classroom)

    assert_not classroom.destroy
    assert_includes classroom.errors.full_messages, "该教室已被班级或课次使用，请先更换教室"
    assert Classroom.exists?(classroom.id)
  end
end
