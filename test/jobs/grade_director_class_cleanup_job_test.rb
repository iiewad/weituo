require "test_helper"

class GradeDirectorClassCleanupJobTest < ActiveJob::TestCase
  test "clears class ownership in a removed scope" do
    director = create_director(role: "manager")
    semester_klasses(:sk_math_2).update!(created_by: director)

    GradeDirectorClassCleanupJob.perform_now(director.id, [ removed_pair ])

    assert_nil semester_klasses(:sk_math_2).reload.created_by_id
  end

  test "keeps classes still covered by a current grant" do
    director = create_director
    semester_klasses(:sk_math_2).update!(created_by: director)

    GradeDirectorClassCleanupJob.perform_now(director.id, [ removed_pair ])

    assert_equal director.id, semester_klasses(:sk_math_2).reload.created_by_id
  end

  test "does not clear another owner's class" do
    director = create_director(role: "manager")
    semester_klasses(:sk_math_2).update!(created_by: users(:two))

    GradeDirectorClassCleanupJob.perform_now(director.id, [ removed_pair ])

    assert_equal users(:two).id, semester_klasses(:sk_math_2).reload.created_by_id
  end

  test "ignores a deleted user" do
    assert_nothing_raised do
      GradeDirectorClassCleanupJob.perform_now(-1, [ removed_pair ])
    end
  end

  private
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
