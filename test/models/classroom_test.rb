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
end
