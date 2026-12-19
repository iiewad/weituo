require "test_helper"

class CampuseTest < ActiveSupport::TestCase
  test "belongs to a school and owns students and teachers" do
    campuse = campuses(:campuse_1)
    assert_equal schools(:school_1), campuse.school
    assert_includes campuse.students, students(:student_7_1)
    assert_includes campuse.teachers, teachers(:math_teacher_1)
  end

  test "owns semesters, grades, subjects and grade_subjects" do
    campuse = campuses(:campuse_1)
    assert_includes campuse.semesters, semesters(:semester_current)
    assert_includes campuse.grades, grades(:grade_7)
    assert_includes campuse.subjects, subjects(:math)
    assert_includes campuse.grade_subjects, grade_subjects(:one)
  end

  test "current and history semesters" do
    campuse = campuses(:campuse_1)
    assert_equal semesters(:semester_current), campuse.current_semester
    assert_equal [ semesters(:semester_previous) ], campuse.history_semesters.to_a
  end

  test "destroy is blocked while the campuse has semesters or business data" do
    campuse = campuses(:campuse_1)

    assert_not campuse.destroy
    assert_includes campuse.errors.full_messages.join, "不能删除"
    assert Campuse.exists?(campuse.id)
    assert_equal 3, Semester.where(campuse_id: campuse.id).count
    assert_includes Student.where(campuse_id: campuse.id).pluck(:id), students(:student_7_1).id
  end

  test "destroying an empty campuse cascades its access records" do
    campuse = Campuse.create!(name: "空白校区", school: schools(:school_1))
    user_campuse = campuse.user_campuses.create!(
      user: users(:one), school: schools(:school_1), role: "admin", grade_ids: []
    )

    assert_difference -> { Campuse.count } => -1,
      -> { UserCampuse.count } => -1 do
      campuse.destroy!
    end
    assert_nil UserCampuse.find_by(id: user_campuse.id)
  end
end
