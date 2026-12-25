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
      assert_selector "turbo-frame#communication-workspace-frame", text: "沟通记录"
      assert_selector "nav[role='tablist'] a", text: "成绩"
      assert_selector "nav[role='tablist'] a", text: "档案与考勤"
      assert_selector "textarea[name='communication_note[student_issue]']"
      fill_in "学生存在的问题", with: "台账抽屉登记沟通"
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "台账抽屉登记沟通"
      find("button[aria-label='关闭']").click
    end

    refute find("#communication-workspace-toggle", visible: :all).checked?
    assert_field "关键词", with: "补课"
    assert_text @student.identity_label
    assert_no_text @classmate.identity_label
    assert CommunicationNote.exists?(student: @student, student_issue: "台账抽屉登记沟通")
  end

  test "切换参照页签与记录类型不丢失已填写的沟通草稿" do
    visit admin_communications_path
    find("tr", text: @student.identity_label).click_button "沟通登记"

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "textarea[name='communication_note[student_issue]']"
      fill_in "学生存在的问题", with: "尚未保存的草稿"

      within("#communication-main-pane nav[role='tablist']") { click_link "成绩" }
      assert_selector "#communication-exam-pane", text: "成绩历史"
      assert_field "学生存在的问题", with: "尚未保存的草稿"

      within("#communication-main-pane nav[role='tablist']") { click_link "档案与考勤" }
      assert_selector "#communication-profile-pane", text: "学员信息"
      assert_field "学生存在的问题", with: "尚未保存的草稿"

      within("#communication-main-pane nav[role='tablist']") { click_link "沟通记录" }
      assert_selector "nav[aria-label='沟通记录类型']"
      assert_field "学生存在的问题", with: "尚未保存的草稿"

      within("nav[aria-label='沟通记录类型']") { click_link "销售沟通" }
      assert_selector "#communication-timeline"
      assert_equal "sales", find("input[name='record_type']", visible: :all).value
      assert_no_text "约定周末补课"
      assert_field "学生存在的问题", with: "尚未保存的草稿"

      within("nav[aria-label='沟通记录类型']") { click_link "全部" }
      assert_text "约定周末补课"
      assert_equal "all", find("input[name='record_type']", visible: :all).value
      assert_field "学生存在的问题", with: "尚未保存的草稿"
    end
  end

  test "编辑记录会高亮对应记录并定位编辑提示，取消编辑后清除" do
    note = CommunicationNote.find_by!(student: @student, student_issue: "约定周末补课")
    visit admin_communications_path
    find("tr", text: @student.identity_label).click_button "沟通登记"

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      within("li#note-#{note.id}") { click_link "编辑" }

      assert_selector "[data-editing-note-id='#{note.id}']"
      assert_selector "[data-editing-banner]", text: "正在编辑 #{note.happened_at.strftime("%Y-%m-%d")} 的记录"
      assert_selector "li#note-#{note.id}.wt-note-editing"
      assert_selector "[data-editing-banner]:focus"

      click_link "取消编辑"
      assert_no_selector "[data-editing-note-id]"
      assert_no_selector "[data-editing-banner]"
      assert_no_selector "li#note-#{note.id}.wt-note-editing"
      assert_button "登记沟通"
    end
  end

  test "关闭未保存沟通需确认，取消确认后保留内容" do
    visit admin_communications_path
    find("tr", text: @student.identity_label).click_button "沟通登记"

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      fill_in "学生存在的问题", with: "关闭前的草稿"
      assert_selector "[data-communication-workspace-dirty-badge]:not(.hidden)", text: "未保存"

      dismiss_confirm("当前沟通记录尚未保存，确定关闭吗？") do
        find("button[aria-label='关闭']").click
      end
      assert find("#communication-workspace-toggle", visible: :all).checked?
      assert_field "学生存在的问题", with: "关闭前的草稿"

      dismiss_confirm("当前沟通记录尚未保存，确定关闭吗？") do
        find("textarea[name='communication_note[student_issue]']").send_keys(:escape)
      end
      assert find("#communication-workspace-toggle", visible: :all).checked?

      accept_confirm("当前沟通记录尚未保存，确定关闭吗？") do
        find("button[aria-label='关闭']").click
      end
      refute find("#communication-workspace-toggle", visible: :all).checked?
    end

    assert_selector "button:focus", text: "沟通登记"
  end

  test "Esc 可关闭沟通抽屉并把焦点归还触发按钮" do
    visit admin_communications_path
    trigger = find("tr", text: @student.identity_label).find("button", text: "沟通登记")
    trigger.click

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "textarea[name='communication_note[student_issue]']"
      find("textarea[name='communication_note[student_issue]']").send_keys(:escape)
    end

    refute find("#communication-workspace-toggle", visible: :all).checked?
    assert_selector "button:focus", text: "沟通登记"
  end

  test "就地编辑保存与删除通过流式刷新工作台" do
    note = CommunicationNote.find_by!(student: @student, student_issue: "约定周末补课")
    visit admin_communications_path
    find("tr", text: @student.identity_label).click_button "沟通登记"

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      within("li#note-#{note.id}") { click_link "编辑" }
      assert_selector "[data-editing-banner]"
      fill_in "学生存在的问题", with: "流式修改后的记录"
      click_button "保存修改"

      assert_text "已更新沟通记录"
      assert_text "流式修改后的记录"
      assert_no_selector "[data-editing-banner]"
      assert_no_selector "[data-editing-note-id]"
      assert_equal "流式修改后的记录", note.reload.student_issue

      accept_confirm("确定删除这条沟通记录？") do
        within("li#note-#{note.id}") { click_button "删除" }
      end
      assert_text "已删除沟通记录"
      assert_no_text "流式修改后的记录"
      assert_no_selector "li#note-#{note.id}"
    end
    refute CommunicationNote.exists?(note.id)
  end

  test "空状态登记按钮会聚焦沟通表单" do
    student = students(:student_7_2)
    visit admin_communication_timeline_path(student)

    assert_selector "#communication-timeline", text: "还没有家校沟通记录"
    click_button "登记第一条沟通"

    assert_selector "textarea[name='communication_note[student_issue]']:focus"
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
      assert_selector "input[type='radio'][name='communication_note[intention]']", count: 3
      assert_selector "input[type='radio'][name='communication_note[intention]'][value='pending'][checked]"
      fill_in "学员情况", with: "系统测试销售沟通"
      find("input[name='communication_note[intention]'][value='interested']").choose
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "系统测试销售沟通"
      assert_text "有意向"
      find("button[aria-label='关闭']").click
    end

    within("tr#student-row-#{student.id}") do
      assert_text "有意向"
      assert_no_text "未联系"
    end
    note = CommunicationNote.find_by!(student_issue: "系统测试销售沟通")
    assert note.sales?
    assert_equal "interested", note.intention
    assert_nil note.score
  end

  test "未入班跟进登记无意向销售沟通时必须填写意见反馈" do
    student = students(:student_7_2)
    visit admin_student_follow_ups_path

    within("tr#student-row-#{student.id}") do
      click_button "登记沟通"
    end

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "textarea[name='communication_note[feedback]']", visible: :all
      assert_no_selector "textarea[name='communication_note[feedback]']"
      fill_in "学员情况", with: "明确暂不报名"
      find("input[name='communication_note[intention]'][value='not_interested']").choose
      assert_selector "textarea[name='communication_note[feedback]'][required]"
      fill_in "意见反馈", with: "家长觉得孩子暂时不需要辅导"
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "无意向"
      assert_text "家长觉得孩子暂时不需要辅导"
      find("button[aria-label='关闭']").click
    end
  end
end
