require "test_helper"

class Mobile::SessionsControllerTest < ActionDispatch::IntegrationTest
  test "unauthenticated access redirects to the mobile login and returns afterwards" do
    get mobile_students_path

    assert_redirected_to mobile_login_path

    post mobile_login_path, params: { name: "user1", password: "password" }

    assert_redirected_to mobile_students_path
  end

  test "login opened directly lands on the workbench" do
    get mobile_login_path

    assert_response :success

    post mobile_login_path, params: { name: "user1", password: "password" }

    assert_redirected_to mobile_root_path
  end

  test "failed login stays on the mobile login page" do
    post mobile_login_path, params: { name: "user1", password: "wrong" }

    assert_redirected_to mobile_login_path
    assert_match "登录失败", flash[:alert]
  end

  test "logout returns to the mobile login page" do
    sign_in_as users(:one)

    delete mobile_logout_path

    assert_redirected_to mobile_login_path
  end
end
