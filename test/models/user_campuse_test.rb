require "test_helper"

class UserCampuseTest < ActiveSupport::TestCase
  test "belongs to user, school and campuse" do
    uc = user_campuses(:uc_1)
    assert_equal users(:one), uc.user
    assert_equal schools(:school_1), uc.school
    assert_equal campuses(:campuse_1), uc.campuse
  end

  test "roles are declared" do
    assert_equal "超级管理员", UserCampuse::ROLES[:admin]
    assert_equal "管理员", UserCampuse::ROLES[:manager]
    assert_equal "年级主任", UserCampuse::ROLES[:grade_director]
  end

  test "school is derived from the selected campus" do
    campuse = schools(:school_1).campuses.create!(name: "第二校区")
    uc = UserCampuse.new(user: users(:one), campuse:, role: "manager")

    assert uc.valid?
    assert_equal campuse.school_id, uc.school_id
  end

  test "grade ids from form are normalized" do
    uc = UserCampuse.new(grade_ids: [ "", "7", "7", "9" ])

    assert_equal [ 7, 9 ], uc.grade_ids
  end

  test "role label falls back to a readable value" do
    assert_equal "超级管理员", UserCampuse.new(role: "admin").role_label
    assert_equal "未设置", UserCampuse.new(role: "").role_label
  end

  test "rejects duplicate campus authorization for the same user" do
    uc = UserCampuse.new(user: users(:one), campuse: campuses(:campuse_1), role: "manager")

    assert_not uc.valid?
    assert_includes uc.errors[:campuse_id], "has already been taken"
  end

  test "requires a role" do
    uc = UserCampuse.new(role: "")

    assert_not uc.valid?
    assert uc.errors[:role].any?
  end

  test "rejects unknown roles" do
    uc = UserCampuse.new(user: users(:one), campuse: schools(:school_1).campuses.create!(name: "第三校区"), role: "owner")

    assert_not uc.valid?
    assert_includes uc.errors[:role], "is not included in the list"
  end

  test "grade director requires grades and genres" do
    uc = UserCampuse.new(user: users(:one), campuse: campuses(:campuse_1), role: "grade_director")

    assert_not uc.valid?
    assert_includes uc.errors[:grade_ids], "年级主任至少选择一个年级"
    assert_includes uc.errors[:genre_ids], "年级主任至少选择一个班型"
  end

  test "genre ids from form are normalized" do
    uc = UserCampuse.new(genre_ids: [ "", "TG", "TG", "CC" ])

    assert_equal [ "TG", "CC" ], uc.genre_ids
  end

  test "grade director slot is unique within a campus and grade" do
    create_director(name: "主任甲", grades: [ grades(:grade_7).id ], genres: [ "TG" ])
    duplicate_user = User.create!(name: "主任乙", password: "password")
    duplicate = UserCampuse.new(
      user: duplicate_user, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:genre_ids], "年级与班型已被其他管理人占用"
  end

  test "grade director can take a different genre in the same grade" do
    create_director(name: "主任甲", grades: [ grades(:grade_7).id ], genres: [ "TG" ])
    another = UserCampuse.new(
      user: User.create!(name: "主任乙", password: "password"),
      campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "JY" ]
    )

    assert another.valid?
  end

  test "manager keeps genre authorization" do
    uc = UserCampuse.new(
      user: User.create!(name: "普通管理员", password: "password"),
      campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    assert uc.valid?
    assert_equal [ "TG" ], uc.genre_ids
    assert uc.student_manager?
  end

  test "manager without genres is valid" do
    uc = UserCampuse.new(
      user: User.create!(name: "校务管理员", password: "password"),
      campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )

    assert uc.valid?
    assert_equal [], Array(uc.genre_ids)
  end

  test "super admin drops genre authorization" do
    uc = UserCampuse.new(
      user: User.create!(name: "超级管理员乙", password: "password"),
      campuse: schools(:school_1).campuses.create!(name: "第四校区"), role: "admin",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    assert uc.valid?
    assert_equal [], uc.genre_ids
    assert_not uc.student_manager?
  end

  test "manager and grade director cannot take the same slot" do
    create_director(name: "主任甲", grades: [ grades(:grade_7).id ], genres: [ "TG" ])
    duplicate = UserCampuse.new(
      user: User.create!(name: "管理员乙", password: "password"),
      campuse: campuses(:campuse_1), role: "manager",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:genre_ids], "年级与班型已被其他管理人占用"
  end

  private
    def create_director(name:, grades:, genres:)
      user = User.create!(name:, password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: grades, genre_ids: genres
      )
      user
    end
end
