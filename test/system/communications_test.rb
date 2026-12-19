require "application_system_test_case"

class CommunicationsTest < ApplicationSystemTestCase
  setup do
    sign_in
    @student = students(:student_7_1)
    @classmate = students(:student_7_3)
    [ @student, @classmate ].each do |student|
      KlassStudent.find_or_create_by!(semester_klass: semester_klasses(:sk_math_2), student:) { |ks| ks.status = "in" }
    end
    # 八年级当前学期班级：让年级筛选有可选的对照数据
    grade_8_klass = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current), grade: grades(:grade_8),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", seq: 1, times: 1
    )
    KlassStudent.create!(semester_klass: grade_8_klass, student: students(:student_8_1), status: "in")

    CommunicationNote.create!(
      student: @student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "约定周末补课", parent_feedback: "家长反馈：约定周末补课", school_plan: "学校方案：约定周末补课", score: 3
    )
    CommunicationNote.create!(
      student: @classmate, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 2.days.ago, channel: "wechat", student_issue: "反馈课堂表现", parent_feedback: "家长反馈：反馈课堂表现", school_plan: "学校方案：反馈课堂表现", score: 3
    )
    # 八年级学员：只有一条 60 天前的评价记录（通过默认开启的预警筛选，但属于近 30 天未沟通）
    CommunicationNote.create!(
      student: students(:student_8_1), campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 60.days.ago, channel: "phone", student_issue: "开学回访", parent_feedback: "家长反馈：开学回访", school_plan: "学校方案：开学回访", score: 4
    )
  end

  test "进入页面默认勾选仅看沟通预警" do
    visit admin_communications_path

    assert_selector "input[name='only_warning'][type='checkbox'][checked]"
  end

  test "关键词点查找后筛选姓名与沟通要点" do
    visit admin_communications_path

    fill_in "关键词", with: "补课"
    click_button "查找"

    assert_text "7_学生1"
    assert_no_text "7_学生3"
  end

  test "年级下拉选择后自动提交" do
    visit admin_communications_path

    select "八年级", from: "年级"

    assert_text "8_学生1"
    assert_no_text "7_学生1"
    assert_link "重置"
  end

  test "仅看近 30 天未沟通勾选后自动提交" do
    visit admin_communications_path

    check "仅看近 30 天未沟通"

    assert_text "8_学生1"
    assert_no_text "7_学生1"
  end

  test "沟通台账打开超大登记抽屉登记并关闭后保留筛选状态" do
    visit admin_communications_path

    fill_in "关键词", with: "补课"
    click_button "查找"
    assert_text @student.identity_label
    assert_no_text @classmate.identity_label

    find("tr", text: @student.identity_label).click_button "沟通登记"

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "turbo-frame#communication-workspace-frame", text: "学员信息"
      assert_text "班级信息"
      assert_text "成绩历史"
      assert_selector "textarea[name='communication_note[student_issue]']"
      fill_in "学生存在的问题", with: "台账抽屉登记沟通"
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "台账抽屉登记沟通"
      find("label[aria-label='关闭']").click
    end

    refute find("#communication-workspace-toggle", visible: :all).checked?
    assert_field "关键词", with: "补课"
    assert_text @student.identity_label
    assert_no_text @classmate.identity_label
    assert CommunicationNote.exists?(student: @student, student_issue: "台账抽屉登记沟通")
  end

  test "未入班跟进行内登记销售沟通后列表展示最新意向" do
    student = students(:student_7_2)
    visit admin_student_follow_ups_path

    within("tr#student-row-#{student.id}") do
      click_button "登记沟通"
    end

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "turbo-frame#communication-workspace-frame", text: "销售沟通登记"
      assert_text "学员情况"
      assert_text "家长需求与顾虑"
      assert_text "跟进计划"
      assert_selector "input[type='radio'][name='communication_note[intention]']", count: 4
      fill_in "学员情况", with: "系统测试销售沟通"
      find("input[name='communication_note[intention]'][value='high']").choose
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "系统测试销售沟通"
      assert_text "高意向"
      find("label[aria-label='关闭']").click
    end

    within("tr#student-row-#{student.id}") do
      assert_text "高意向"
      assert_no_text "未联系"
    end
    note = CommunicationNote.find_by!(student_issue: "系统测试销售沟通")
    assert note.sales?
    assert_equal "high", note.intention
    assert_nil note.score
  end
end
