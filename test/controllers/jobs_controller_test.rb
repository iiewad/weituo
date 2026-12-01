require "test_helper"

class JobsControllerTest < ActionDispatch::IntegrationTest
  test "requires login" do
    get "/jobs"

    assert_redirected_to "/session/new"
  end

  test "rejects non super admins" do
    sign_in_as users(:two)

    get "/jobs"

    assert_redirected_to "/"
    assert_match "无权限访问该页面", flash[:alert]
  end

  test "renders the jobs dashboard for super admins" do
    sign_in_as users(:one)

    get "/jobs"

    assert_response :success
  end
end
