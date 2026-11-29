require "test_helper"

class GradeDirectorClassAssignmentJobTest < ActiveJob::TestCase
  test "assigns current semester classes matching the director grant" do
    director = User.create!(name: "后台分配主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    run = GradeDirectorSyncRun.create!(
      user: director, job_type: "assignment", params: { "school_id" => schools(:school_1).id }
    )

    GradeDirectorClassAssignmentJob.perform_now(run.id)

    assert_equal director.id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal director.id, semester_klasses(:sk_math_3).reload.grade_director_id
    assert_nil semester_klasses(:sk_math_1).reload.grade_director_id
    assert_equal "succeeded", run.reload.status
  end

  test "marks the run finished when the school no longer exists" do
    run = GradeDirectorSyncRun.create!(
      user: users(:one), job_type: "assignment", params: { "school_id" => -1 }
    )

    assert_nothing_raised { GradeDirectorClassAssignmentJob.perform_now(run.id) }

    assert_equal "succeeded", run.reload.status
  end

  test "ignores a missing run" do
    assert_nothing_raised { GradeDirectorClassAssignmentJob.perform_now(-1) }
  end
end
