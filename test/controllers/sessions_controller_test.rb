require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  test "new" do
    get new_session_path
    assert_response :success
  end

  test "create with valid credentials" do
    assert_difference -> { Ahoy::Event.where(name: "登录").count }, 1 do
      post session_path, params: { name: "user1", password: "password" }
    end

    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create with invalid credentials" do
    post session_path, params: { name: "user1", password: "wrong" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as users(:one)

    assert_difference -> { Ahoy::Event.where(name: "退出登录").count }, 1 do
      delete session_path
    end

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id].to_s
  end
end
