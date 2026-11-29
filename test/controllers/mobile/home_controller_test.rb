require "test_helper"

class Mobile::HomeControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "workbench shows campus, semester and both entries" do
    get mobile_root_path

    assert_response :success
    assert_select ".m-topbar__title", text: "维拓校务"
    assert_match campuses(:campuse_1).name, response.body
    assert_select "a[href='#{mobile_semester_klasses_path}']"
    assert_select "a[href='#{mobile_students_path}']"
  end

  test "workbench still renders when the campus has no semester" do
    Semester.where(campuse: campuses(:campuse_1)).destroy_all

    get mobile_root_path

    assert_response :success
    assert_match "还没有学期", response.body
    assert_no_match "选班级、选课次", response.body
  end

  test "context update switches the semester in the session" do
    patch mobile_context_path, params: {
      campuse_id: campuses(:campuse_1).id, semester_id: semesters(:semester_previous).id
    }

    assert_redirected_to mobile_root_path
    assert_equal semesters(:semester_previous).id, session[:current_semester_id]
    assert_equal campuses(:campuse_1).id, session[:current_campuse_id]
  end

  test "context update rejects campuses the account cannot access" do
    other = Campuse.create!(name: "其他校区", school: schools(:school_1))

    patch mobile_context_path, params: { campuse_id: other.id }

    assert_redirected_to mobile_root_path
    assert_match "未授权", flash[:alert]
    assert_equal campuses(:campuse_1).id, session[:current_campuse_id]
  end
end
