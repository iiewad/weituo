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

  test "stores a long mobile user agent without overflowing sessions.user_agent" do
    long_user_agent = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 " * 10

    post mobile_login_path,
      params: { name: "user1", password: "password" },
      headers: { "User-Agent" => long_user_agent }

    assert_redirected_to mobile_root_path
    assert_equal long_user_agent, users(:one).sessions.order(:id).last.user_agent
  end

  test "shows captcha after repeated failures and enforces it" do
    with_memory_cache do
      3.times do
        post mobile_login_path, params: { name: "user1", password: "wrong" }
        assert_redirected_to mobile_login_path
      end

      get mobile_login_path
      assert_response :success
      assert_select "input[name=captcha]"
      assert_select "img[src=?]", session_captcha_path

      post mobile_login_path, params: { name: "user1", password: "password" }
      assert_redirected_to mobile_login_path
      assert_match "验证码", flash[:alert]
      assert_nil cookies[:session_id]
    end
  end

  test "logs in with a valid captcha after failures" do
    with_memory_cache do
      3.times { post mobile_login_path, params: { name: "user1", password: "wrong" } }

      with_captcha_code("AB3D") do
        get session_captcha_path
        post mobile_login_path, params: { name: "user1", password: "password", captcha: "ab3d" }
      end

      assert_redirected_to mobile_root_path
      assert cookies[:session_id]
    end
  end

  test "shares failure counters with desktop login" do
    with_memory_cache do
      3.times { post session_path, params: { name: "user1", password: "wrong" } }

      get mobile_login_path
      assert_select "input[name=captcha]"
    end
  end

  test "logout" do
    sign_in_as users(:one)

    delete mobile_logout_path

    assert_redirected_to mobile_login_path
  end
end
