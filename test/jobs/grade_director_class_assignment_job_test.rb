require "test_helper"

class GradeDirectorClassAssignmentJobTest < ActiveJob::TestCase
  test "assigns current semester classes matching the director grant" do
    director = User.create!(name: "后台分配主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    GradeDirectorClassAssignmentJob.perform_now(director.id, schools(:school_1).id)

    assert_equal director.id, semester_klasses(:sk_math_2).reload.created_by_id
    assert_equal director.id, semester_klasses(:sk_math_3).reload.created_by_id
    assert_nil semester_klasses(:sk_math_1).reload.created_by_id
  end

  test "ignores a deleted user or school" do
    assert_nothing_raised do
      GradeDirectorClassAssignmentJob.perform_now(-1, schools(:school_1).id)
      GradeDirectorClassAssignmentJob.perform_now(users(:one).id, -1)
    end
  end
end
