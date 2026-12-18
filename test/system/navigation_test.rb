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

  test "未入班学员跟进页可按姓名搜索" do
    visit admin_student_follow_ups_path

    fill_in "姓名搜索", with: "7_学生2"
    click_button "查找"

    assert_text "7_学生2"
    assert_no_text "7_学生3"
  end

  test "统计报表默认统计总表，可切换到班级预留页签" do
    visit admin_statistics_reports_path

    assert_text "统计报表"
    assert_text "预留基数（科次）"
    assert_no_text "统计班级"

    click_link "班级预留", exact: true

    assert_text "统计班级"
    assert_text "平均预留率"
    assert_selector "label.drawer-button", text: "详情"
  end

  test "统计总表用二级子页签切换六个区块" do
    visit admin_statistics_reports_path

    assert_selector "h2", text: "汇总", exact_text: true
    assert_no_selector "h2", text: "明细", exact_text: true
    assert_text "口径"
    assert_text "预留基数（科次）"
    assert_selector "nav[aria-label='统计总表子页签'] a.tab-active", text: "汇总"

    click_link "明细", exact: true

    assert_selector "h2", text: "明细", exact_text: true
    assert_no_selector "h2", text: "汇总", exact_text: true
    assert_text "预留基数（科次）"
    assert_match(/section=detail/, current_url)
  end

  test "班级列表可通过学期筛选查看其它学期" do
    visit admin_semester_klasses_path
    assert_text semester_klasses(:sk_math_2).name
    assert_no_text semester_klasses(:sk_math_1).name

    # 学期筛选切换后自动提交，列表与统计卡一起更新
    select semesters(:semester_previous).name, from: "q_semester_id_eq"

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
