require "test_helper"

class GradeDirectorScopeTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @director = User.create!(name: "槽位主任", password: "password")
    @grant = UserCampuse.create!(
      user: @director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
  end

  test "mirrors the grant's grade and genre pairs" do
    assert_equal [ [ @campuse.id, grades(:grade_7).id, "TG" ] ],
      scopes_for(@grant).pluck(:campuse_id, :grade_id, :genre)
  end

  test "replaces scopes when the grant changes" do
    @grant.update!(grade_ids: [ grades(:grade_8).id ], genre_ids: [ "JY" ])

    assert_equal [ [ grades(:grade_8).id, "JY" ] ], scopes_for(@grant).pluck(:grade_id, :genre)
  end

  test "keeps scopes when the role changes to manager" do
    @grant.update!(role: "manager")

    assert_equal [ [ grades(:grade_7).id, "TG" ] ], scopes_for(@grant).pluck(:grade_id, :genre)
  end

  test "clears scopes when the role changes to super admin" do
    @grant.update!(role: "admin")

    assert_empty scopes_for(@grant)
  end

  test "mirrors manager grants too" do
    manager = User.create!(name: "槽位管理员", password: "password")
    grant = UserCampuse.create!(
      user: manager, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_8).id ], genre_ids: [ "JY" ]
    )

    assert_equal [ [ @campuse.id, grades(:grade_8).id, "JY" ] ],
      scopes_for(grant).pluck(:campuse_id, :grade_id, :genre)
  end

  test "clears scopes when the grant is destroyed" do
    @grant.destroy!

    assert_equal 0, GradeDirectorScope.where(user_campuse_id: @grant.id).count
  end

  test "the database rejects a second grant on the same slot" do
    other_user = User.create!(name: "并发主任", password: "password")
    other_grant = UserCampuse.create!(
      user: other_user, campuse: @campuse, role: "manager",
      grade_ids: [ grades(:grade_7).id ]
    )

    assert_raises(ActiveRecord::RecordNotUnique) do
      GradeDirectorScope.new(
        user_campuse: other_grant, campuse: @campuse,
        grade: grades(:grade_7), genre: "TG"
      ).save!(validate: false)
    end
  end

  test "rejects a second grant covering an occupied slot" do
    other_user = User.create!(name: "冲突主任", password: "password")

    error = assert_raises(ActiveRecord::RecordInvalid) do
      UserCampuse.create!(
        user: other_user, campuse: @campuse, role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
    end

    assert_includes error.record.errors[:genre_ids], "年级与班型已被其他管理人占用"
  end

  private
    def scopes_for(grant)
      GradeDirectorScope.where(user_campuse_id: grant.id)
    end
end
