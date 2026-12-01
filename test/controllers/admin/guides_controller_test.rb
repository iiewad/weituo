require "test_helper"

class Admin::GuidesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "complete records the guide as finished for the current user" do
    users(:one).update!(guide_completed_at: nil)

    post admin_complete_guide_path, as: :json

    assert_response :success
    assert_not_nil users(:one).reload.guide_completed_at
  end

  test "show renders the guide content and table of contents" do
    get admin_guide_path

    assert_response :success
    assert_select "h1", text: "操作指南"
    assert_select "aside a[href^='#guide-section-']", minimum: 10
    assert_select "article.guide-content h2", text: /登录与全局操作/
    assert_select "a[title='操作指南'][aria-current='page']"
  end

  test "admin sees the full guide without the filtered notice" do
    get admin_guide_path

    assert_select "article h2", text: /教师管理/
    assert_select "article h2", text: /用户管理/
    assert_select "article h3", text: /审计日志/
    assert_select "article", text: /只列出当前学期实际有班级的年级和科目/
    assert_select "article", text: /手机浏览器打开/
    assert_select "article", text: /已按当前账号权限/, count: 0
  end

  test "manager guide hides the super-admin-only audit section" do
    sign_in_as users(:two)

    get admin_guide_path

    assert_select "article h2", text: /教师管理/
    assert_select "article h3", text: /审计日志/, count: 0
    assert_select "article", text: /已按当前账号权限（管理员）/
  end

  test "grade director guide only includes sections they can operate" do
    user_campuses(:uc_2).update!(role: "grade_director", genre_ids: [ "TG" ])
    sign_in_as users(:two)

    get admin_guide_path

    assert_select "article h2", text: /教师管理/, count: 0
    assert_select "article h2", text: /用户管理/, count: 0
    assert_select "article h2", text: /复制班级/, count: 0
    assert_select "article h2", text: /学校与基础配置/, count: 0
    assert_select "article h2", text: /班级详情与考勤/
    assert_select "article h3", text: /排除特殊学员/
    assert_select "article", text: /只列出当前学期实际有班级的年级和科目/
    assert_select "article", text: /手机浏览器打开/
    assert_select "article", text: /已按当前账号权限（年级主任）/
  end
end
