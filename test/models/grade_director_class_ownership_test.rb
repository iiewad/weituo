require "test_helper"

class GradeDirectorClassOwnershipTest < ActiveSupport::TestCase
  test "backfills only classes created by the active director" do
    director = create_director
    director_class = semester_klasses(:sk_math_2)
    director_class.update!(created_by: director, grade_director: nil)
    admin_class = semester_klasses(:sk_math_3)
    admin_class.update!(created_by: users(:one), grade_director: nil)

    assert_equal 1, GradeDirectorClassOwnership.backfill!(dry_run: true)
    assert_nil director_class.reload.grade_director_id

    assert_equal 1, GradeDirectorClassOwnership.backfill!
    assert_equal director.id, director_class.reload.grade_director_id
    assert_nil admin_class.reload.grade_director_id
  end

  test "backfill skips classes in historical semesters" do
    director = create_director
    historical = semester_klasses(:sk_math_1)
    historical.update!(created_by: director, grade_director: nil)

    assert_equal 0, GradeDirectorClassOwnership.backfill!
    assert_nil historical.reload.grade_director_id
  end

  test "clearing released pairs keeps historical assignments untouched" do
    director = create_director
    historical = semester_klasses(:sk_math_1)
    current = semester_klasses(:sk_math_2)
    historical.update!(grade_director: director)
    current.update!(grade_director: director)
    UserCampuse.where(user: director).delete_all

    removed = [ { "campuse_id" => campuses(:campuse_1).id, "grade_id" => grades(:grade_7).id, "genre" => "TG" } ]
    assert_equal 1, GradeDirectorClassOwnership.clear!(director, removed)
    assert_nil current.reload.grade_director_id
    assert_equal director.id, historical.reload.grade_director_id
  end

  test "managers with grade and genre authorization are class owners" do
    manager = User.create!(name: "带班型管理员", password: "password")
    UserCampuse.create!(
      user: manager, campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    campuse_id = campuses(:campuse_1).id
    assert_equal manager, GradeDirectorClassOwnership.owner_for(campuse_id, grades(:grade_7).id, "TG")
    assert GradeDirectorClassOwnership.valid_owner?(manager, campuse_id, grades(:grade_7).id, "TG")

    assert_equal 3, GradeDirectorClassOwnership.assign_current_semester!(manager)
    assert_equal manager.id, semester_klasses(:sk_math_2).reload.grade_director_id
    assert_equal manager.id, semester_klasses(:sk_math_3).reload.grade_director_id
    assert_equal manager.id, semester_klasses(:sk_eng_c1).reload.grade_director_id
  end

  test "visibility follows the authorized grade, not the owner label" do
    director = create_director
    legacy = semester_klasses(:sk_math_2)
    legacy.update!(created_by: director, grade_director: nil)
    access = AdminAccess.new(
      user: director, campuse: campuses(:campuse_1), semester: semesters(:semester_current)
    )

    # 年级主任可见授权年级内的全部班级，缺少归属标签不影响可见性
    assert_equal [ legacy.id ], access.visible_klasses(SemesterKlass.where(id: legacy.id)).ids

    GradeDirectorClassOwnership.backfill!

    assert_equal director.id, legacy.reload.grade_director_id
    assert_equal [ legacy.id ], access.visible_klasses(SemesterKlass.where(id: legacy.id)).ids
  end

  private
    def create_director
      user = User.create!(name: "归属主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
