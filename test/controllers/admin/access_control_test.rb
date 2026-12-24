require "test_helper"

class Admin::AccessControlTest < ActionDispatch::IntegrationTest
  test "manager can manage school affairs but not system settings" do
    sign_in_as users(:two)

    [ admin_teachers_path, admin_referrals_path, admin_users_path, admin_semesters_path,
      admin_semester_calendar_path, admin_grade_subjects_path, admin_day_schools_path, admin_semester_setup_path,
      admin_student_follow_ups_path, admin_duplicate_students_path ].each do |path|
      get path
      assert_response :success
    end

    get admin_schools_path
    assert_redirected_to root_path
    get admin_audit_logs_path
    assert_redirected_to root_path
  end

  test "manager sees every school affairs menu but not system settings" do
    sign_in_as users(:two)

    get root_path

    assert_response :success
    [ "教师管理", "学期管理", "日校管理", "用户管理" ].each do |title|
      assert_select "a[title='#{title}']"
    end
    # 升年级 / 校历已并入「学期管理」页内入口，不再单列侧边栏菜单
    [ "升年级", "校历" ].each do |title|
      assert_select "a.wt-side-link[title='#{title}']", count: 0
    end
    [ "学校管理", "审计日志" ].each do |title|
      assert_select "a[title='#{title}']", count: 0
    end
  end

  test "grade director can use class/student/referral pages but not report/teacher/user pages" do
    director = create_grade_director
    sign_in_as director

    get admin_semester_klasses_path
    assert_response :success
    get admin_students_path
    assert_response :success
    get admin_student_follow_ups_path
    assert_response :success
    get admin_duplicate_students_path
    assert_response :success
    get admin_statistics_reports_path
    assert_redirected_to root_path
    assert_match "无权限访问该页面", flash[:alert]

    get admin_teachers_path
    assert_redirected_to root_path
    assert_match "年级主任无权限访问该页面", flash[:alert]
    get admin_semester_calendar_path
    assert_redirected_to root_path
    assert_match "无权限执行此操作", flash[:alert]
    # 推荐看板已对年级主任开放，数据按授权年级过滤
    get admin_referrals_path
    assert_response :success
    get admin_users_path
    assert_redirected_to root_path
  end

  test "authenticated user can open the login page without admin sidebar" do
    sign_in_as users(:one)

    get new_session_path

    assert_response :success
    assert_select ".wt-sidebar", count: 0
  end

  test "blank role grant cannot access data pages" do
    user = User.create!(name: "空角色入口#{User.count}", password: "password")
    UserCampuse.new(
      user:, school: schools(:school_1), campuse: campuses(:campuse_1), role: "",
      grade_ids: [ grades(:grade_7).id ]
    ).save!(validate: false)
    sign_in_as user

    [ admin_students_path, admin_student_follow_ups_path, admin_duplicate_students_path, admin_semester_klasses_path,
      admin_statistics_reports_path, admin_reservations_path ].each do |path|
      get path
      assert_redirected_to root_path
      assert_match "无权限访问该页面", flash[:alert]
    end
  end

  test "admin can access system settings" do
    sign_in_as users(:one)

    get admin_users_path
    assert_response :success
    get admin_schools_path
    assert_response :success
    get admin_grade_subjects_path
    assert_response :success
    get admin_day_schools_path
    assert_response :success
  end

  test "student exclusion page follows role capabilities" do
    sign_in_as users(:two)
    get admin_student_exclusions_path
    assert_response :success

    director = create_grade_director
    sign_in_as director
    get admin_student_exclusions_path
    assert_response :success

    patch approve_admin_student_exclusion_path(1)
    assert_redirected_to root_path
    assert_match "无权限审批排除申请", flash[:alert]
  end

  private
    def create_grade_director
      user = User.create!(name: "入口主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
