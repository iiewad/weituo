require "application_system_test_case"

class NavigationTest < ApplicationSystemTestCase
  setup { sign_in }

  test "学员列表可按姓名搜索" do
    visit admin_students_path

    fill_in "姓名搜索", with: "7_学生1"
    click_button "查找"

    assert_text "7_学生1"
    assert_no_text "7_学生2"
  end

  test "统计报表默认概览，可切换到班级预留页签" do
    visit admin_statistics_reports_path

    assert_text "统计报表"
    assert_text "预留基数（科次）"
    assert_no_text "统计班级"

    click_link "班级预留", exact: true

    assert_text "统计班级"
    assert_text "平均预留率"
    assert_selector "label.drawer-button", text: "详情"
  end

  test "新增/拓科/回流报表页签展示分学期汇总与详情" do
    visit admin_statistics_reports_path(tab: "grade")

    assert_text "新增/拓科/回流报表"
    assert_text "口径"
    assert_text semesters(:semester_current).name
    assert_selector "table"
    assert_selector "label.drawer-button", text: "详情"
  end

  test "顶栏切换学期后班级列表随之更新" do
    visit admin_semester_klasses_path
    assert_text semester_klasses(:sk_math_2).name
    assert_no_text semester_klasses(:sk_math_1).name

    find(".dropdown-end [role=button]").click
    click_link semesters(:semester_previous).name
    # 链接由 Turbo 异步导航，等切换请求落地再进入列表页，避免竞态。
    assert_text "学期切换成功"

    visit admin_semester_klasses_path
    assert_text semester_klasses(:sk_math_1).name
    assert_no_text semester_klasses(:sk_math_2).name
  end

  test "点击班级卡片进入考勤详情" do
    visit admin_semester_klasses_path

    click_link semester_klasses(:sk_math_2).name

    assert_current_path admin_semester_klass_path(semester_klasses(:sk_math_2))
    assert_text "在班"
    assert_text "课次"
  end
end
