require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  test "new" do
    get new_session_path
    assert_response :success
    assert_select "input[name=captcha]", count: 0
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

  test "shows captcha after three failed logins and enforces it" do
    with_memory_cache do
      3.times do
        post session_path, params: { name: "user1", password: "wrong" }
        assert_redirected_to new_session_path
      end

      get new_session_path
      assert_response :success
      assert_select "input[name=captcha]"
      assert_select "img[src=?]", session_captcha_path

      post session_path, params: { name: "user1", password: "password" }
      assert_redirected_to new_session_path
      assert_match "验证码", flash[:alert]
      assert_nil cookies[:session_id]
    end
  end

  test "logs in with a valid captcha after failures and resets counters" do
    with_memory_cache do
      3.times { post session_path, params: { name: "user1", password: "wrong" } }

      with_captcha_code("AB3D") do
        get session_captcha_path
        assert_response :success

        assert_difference -> { Ahoy::Event.where(name: "登录").count }, 1 do
          post session_path, params: { name: "user1", password: "password", captcha: "ab3d" }
        end
      end

      assert_redirected_to root_path
      assert cookies[:session_id]
      assert_equal 0, LoginAttempts.failure_count(ip: "127.0.0.1", name: "user1")

      delete session_path
      get new_session_path
      assert_select "input[name=captcha]", count: 0
    end
  end

  test "wrong captcha is rejected without checking credentials" do
    with_memory_cache do
      3.times { post session_path, params: { name: "user1", password: "wrong" } }

      with_captcha_code("AB3D") do
        get session_captcha_path
        post session_path, params: { name: "user1", password: "password", captcha: "ZZZZ" }
      end

      assert_redirected_to new_session_path
      assert_match "验证码", flash[:alert]
      assert_nil cookies[:session_id]
      assert_equal 3, LoginAttempts.failure_count(ip: "127.0.0.1", name: "user1")
    end
  end

  test "captcha is consumed after a failed password attempt" do
    with_memory_cache do
      3.times { post session_path, params: { name: "user1", password: "wrong" } }

      with_captcha_code("AB3D") do
        get session_captcha_path
        post session_path, params: { name: "user1", password: "wrong", captcha: "ab3d" }

        assert_redirected_to new_session_path
        assert_match "登录失败", flash[:alert]

        post session_path, params: { name: "user1", password: "password", captcha: "ab3d" }
      end

      assert_redirected_to new_session_path
      assert_match "验证码", flash[:alert]
      assert_nil cookies[:session_id]
    end
  end

  test "captcha endpoint returns a non-cacheable png" do
    with_captcha_code("AB3D") do
      get session_captcha_path
    end

    assert_response :success
    assert_equal "image/png", response.media_type
    assert_includes response.headers["Cache-Control"], "no-store"
    assert response.body.b.start_with?("\x89PNG\r\n\x1a\n".b)
  end
end
