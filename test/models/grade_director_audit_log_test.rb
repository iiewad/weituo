require "test_helper"

class GradeDirectorAuditLogTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @director = User.create!(name: "审计主任", password: "password")
  end

  test "records every added grant pair" do
    assert_difference -> { GradeDirectorAuditLog.where(event: "grant_added").count }, 2 do
      create_grant(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG", "JY" ])
    end

    rows = GradeDirectorAuditLog.where(event: "grant_added", user: @director)
    assert_equal [ [ grades(:grade_7).id, "JY" ], [ grades(:grade_7).id, "TG" ] ],
      rows.pluck(:grade_id, :genre).sort
  end

  test "records removed and added pairs when the grant changes" do
    grant = create_grant
    grant.update!(grade_ids: [ grades(:grade_8).id ], genre_ids: [ "JY" ])

    assert GradeDirectorAuditLog.exists?(
      event: "grant_removed", user: @director,
      grade_id: grades(:grade_7).id, genre: "TG"
    )
    assert GradeDirectorAuditLog.exists?(
      event: "grant_added", user: @director,
      grade_id: grades(:grade_8).id, genre: "JY"
    )
  end

  test "records grant removal when the grant is destroyed" do
    grant = create_grant

    assert_difference -> { GradeDirectorAuditLog.where(event: "grant_removed").count }, 1 do
      grant.destroy!
    end
  end

  test "records manual class assignment and release" do
    director = create_grant.user
    klass = semester_klasses(:sk_math_2)

    klass.update!(grade_director: director)
    assert GradeDirectorAuditLog.exists?(
      event: "class_assigned", user: director, semester_klass: klass
    )

    klass.update!(grade_director: nil)
    assert GradeDirectorAuditLog.exists?(
      event: "class_released", user: director, semester_klass: klass
    )
  end

  test "records bulk assignment through GradeDirectorClassOwnership" do
    director = create_grant.user

    GradeDirectorClassOwnership.assign_current_semester!(director)

    assert GradeDirectorAuditLog.exists?(
      event: "class_assigned", user: director, semester_klass: semester_klasses(:sk_math_2)
    )
    assert GradeDirectorAuditLog.exists?(
      event: "class_assigned", user: director, semester_klass: semester_klasses(:sk_math_3)
    )
  end

  test "deleting a campus cascades its audit logs" do
    campus = School.create!(name: "级联删除学校").campuses.create!(name: "级联删除校区")
    user = User.create!(name: "级联删除主任", password: "password")
    grant = UserCampuse.new(
      user:, campuse: campus, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    GradeDirectorAuditLog.record_grant_changes!(grant:, added: [ [ grades(:grade_7).id, "TG" ] ], removed: [])

    assert_difference -> { GradeDirectorAuditLog.count }, -1 do
      campus.destroy!
    end

    assert_not GradeDirectorAuditLog.exists?(campuse_id: campus.id)
  end

  private
    def create_grant(grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ])
      UserCampuse.create!(
        user: @director, campuse: @campuse, role: "grade_director",
        grade_ids:, genre_ids:
      )
    end
end
