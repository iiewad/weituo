require "test_helper"

class AdminControllerTest < ActionDispatch::IntegrationTest
  test "index works when no semester is marked current" do
    Semester.update_all(current: false)
    sign_in_as users(:one)

    get root_path

    assert_response :success
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_previous).name)} ·/
  end

  test "admin pages require authentication" do
    [
      root_path,
      admin_students_path,
      admin_semester_klasses_path,
      admin_statistics_reports_path,
      admin_teachers_path,
      admin_users_path,
      admin_schools_path,
      admin_guide_path
    ].each do |path|
      get path
      assert_redirected_to new_session_path, "#{path} should require login"
    end
  end

  test "sets the current campus, school and semester" do
    sign_in_as users(:one)

    get root_path

    assert_response :success
    assert_equal campuses(:campuse_1).id, session[:current_campuse_id]
    assert_equal schools(:school_1).id, session[:current_school_id]
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_current).name)} ·/
  end

  test "current semester follows the flag set in semester management" do
    sign_in_as users(:one)

    semesters(:semester_next).update!(current: true)
    get root_path

    assert_response :success
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_next).name)} ·/
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_current).name)} ·/, count: 0
  end

  test "user without any campus authorization is signed out with a hint" do
    user = User.create!(name: "no_campus", password: "password")
    sign_in_as user

    get root_path

    assert_redirected_to new_session_path
    assert_match "尚未分配校区", flash[:alert]
  end

  test "bootstrap mode redirects to school settings when no campus exists" do
    sign_in_as users(:one)
    campuses(:campuse_1).destroy!

    get root_path

    assert_redirected_to admin_schools_path
    assert_match "尚未配置校区", flash[:alert]

    get admin_schools_path
    assert_response :success
    assert_select "table", text: /学校/
  end

  test "bootstrap mode allows creating the first campus and restores context" do
    user = users(:one)
    sign_in_as user
    campuses(:campuse_1).destroy!
    assert_empty user.reload.campuses

    put admin_school_path(schools(:school_1)), params: {
      school: { campuses_attributes: { "0" => { name: "恢复校区" } } }
    }

    assert_redirected_to admin_schools_path
    campuse = Campuse.find_by!(name: "恢复校区")
    assert_includes user.reload.campuses, campuse

    get root_path
    assert_response :success
    assert_equal campuse.id, session[:current_campuse_id]
  end

  test "write actions require authentication" do
    post admin_students_path, params: { student: { name: "未登录" } }
    assert_redirected_to new_session_path

    put admin_student_path(students(:student_7_1)), params: { student: { name: "未登录" } }
    assert_redirected_to new_session_path
  end
end
