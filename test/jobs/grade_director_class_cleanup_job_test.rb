require "test_helper"

class GradeDirectorClassCleanupJobTest < ActiveJob::TestCase
  test "clears class ownership in a removed scope" do
    director = create_director(role: "manager")
    semester_klasses(:sk_math_2).update!(grade_director: director)
    run = create_run(director)

    GradeDirectorClassCleanupJob.perform_now(run.id)

    assert_nil semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal "succeeded", run.reload.status
  end

  test "keeps classes still covered by a current grant" do
    director = create_director
    semester_klasses(:sk_math_2).update!(grade_director: director)
    assert_equal director.id, semester_klasses(:sk_math_2).reload.grade_director_id
    run = create_run(director)

    GradeDirectorClassCleanupJob.perform_now(run.id)

    assert_equal director.id, semester_klasses(:sk_math_2).reload.grade_director_id
  end

  test "does not clear another owner's class" do
    director = create_director(role: "manager")
    semester_klasses(:sk_math_2).update!(grade_director: users(:two))
    assert_equal users(:two).id, semester_klasses(:sk_math_2).reload.grade_director_id
    run = create_run(director)

    GradeDirectorClassCleanupJob.perform_now(run.id)

    assert_equal users(:two).id, semester_klasses(:sk_math_2).reload.grade_director_id
  end

  test "ignores a missing run" do
    assert_nothing_raised { GradeDirectorClassCleanupJob.perform_now(-1) }
  end

  private
    def create_run(director, removed_pairs: [ removed_pair ])
      GradeDirectorSyncRun.create!(
        user: director, job_type: "cleanup", params: { "removed_pairs" => removed_pairs }
      )
    end

    def removed_pair
      {
        "campuse_id" => campuses(:campuse_1).id,
        "grade_id" => grades(:grade_7).id,
        "genre" => "TG"
      }
    end

    def create_director(role: "grade_director")
      user = User.create!(name: "清理主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role:,
        grade_ids: [ grades(:grade_7).id ], genre_ids: role == "grade_director" ? [ "TG" ] : []
      )
      user
    end
end
