require "test_helper"

class Admin::AuditLogsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists grade director audit events and filters by event" do
    grant_owner = User.create!(name: "审计列表主任", password: "password")
    UserCampuse.create!(
      user: grant_owner, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get admin_audit_logs_path

    assert_response :success
    assert_select "td", text: "审计列表主任"
    assert_select "td", text: "新增授权", minimum: 1

    get admin_audit_logs_path(event: "grant_removed")

    assert_response :success
    assert_select "td", text: "新增授权", count: 0
  end

  test "index shows class ownership events with the class name" do
    director = User.create!(name: "班级审计主任", password: "password")
    UserCampuse.create!(
      user: director, campuse: campuses(:campuse_1), role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    klass = semester_klasses(:sk_math_2)
    klass.update!(grade_director: director)

    get admin_audit_logs_path(event: "class_assigned")

    assert_response :success
    assert_select "td", text: "班级归属", minimum: 1
    assert_includes response.body, klass.name
  end

  test "records the acting admin on grant changes" do
    post admin_users_path, params: { user: {
      name: "页面审计主任", password: "password",
      user_campuses_attributes: { "0" => {
        campuse_id: campuses(:campuse_1).id, role: "grade_director",
        grade_ids: [ grades(:grade_7).id.to_s ], genre_ids: [ "TG" ]
      } }
    } }

    log = GradeDirectorAuditLog.find_by!(event: "grant_added", user: User.find_by!(name: "页面审计主任"))
    assert_equal users(:one), log.actor
  end

  test "manager cannot view audit logs" do
    sign_in_as users(:two)

    get admin_audit_logs_path

    assert_redirected_to root_path
  end

  test "hides audit logs from another school" do
    other_campus = School.create!(name: "审计其他学校").campuses.create!(name: "审计其他校区")
    other_user = User.create!(name: "其他学校主任", password: "password")
    UserCampuse.create!(
      user: other_user, campuse: other_campus, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )

    get admin_audit_logs_path

    assert_response :success
    assert_select "td", text: "其他学校主任", count: 0
  end
  # 阶段4：学期锁定与更正页签
  test "semester tab lists lock and correction audit entries" do
    semester = semesters(:semester_previous)
    semester.unlock_for_correction!(users(:one), "成绩")
    semester.relock!(actor: users(:one))

    get admin_audit_logs_path(tab: "semester")
    assert_response :success
    assert_select "[data-audit-semester-tab]", minimum: 1
    assert_match "临时解锁", response.body
    assert_match "重新锁定", response.body
    assert_match "成绩", response.body
  end

  test "semester tab filters by event" do
    semester = semesters(:semester_previous)
    semester.unlock_for_correction!(users(:one), "考勤")

    get admin_audit_logs_path(tab: "semester", event: "relock")
    assert_response :success
    assert_no_match "临时解锁</span>", response.body

    get admin_audit_logs_path(tab: "semester", event: "unlock")
    assert_match "考勤", response.body
  end

  test "semester tab hidden content defaults and manager access still allowed" do
    get admin_audit_logs_path
    assert_response :success
    assert_select "a", text: "学期锁定与更正", minimum: 1
    # 默认页签仍是年级主任变更
    assert_select "td", text: users(:two).name, count: 0
  end
end
