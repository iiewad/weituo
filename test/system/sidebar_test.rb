require "application_system_test_case"

class SidebarTest < ApplicationSystemTestCase
  setup { sign_in }

  test "侧栏可折叠为图标条并跨页面保持" do
    assert_selector "span.wt-sidebar-text", visible: :visible
    assert_selector "a[title='在班学员管理']"
    assert_selector "a[title='未入班学员跟进']"
    assert_selector "a[title='重名检查']"
    assert_no_selector "html.wt-sidebar-collapsed"

    find("[data-sidebar-toggle]").click

    assert_selector "html.wt-sidebar-collapsed"
    assert_no_selector "span.wt-sidebar-text", visible: :visible

    # localStorage 里的状态在重新加载后仍然生效
    visit root_path
    assert_selector "html.wt-sidebar-collapsed"

    find("[data-sidebar-toggle]").click
    assert_no_selector "html.wt-sidebar-collapsed"
    assert_selector "span.wt-sidebar-text", visible: :visible
  end

  test "图标条状态下仍可通过图标导航" do
    find("[data-sidebar-toggle]").click

    find("a[title='统计报表']").click

    assert_current_path admin_statistics_reports_path
    assert_text "统计报表"
  end
end
