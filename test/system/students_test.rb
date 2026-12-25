require "application_system_test_case"

class StudentsTest < ApplicationSystemTestCase
  test "可以通过抽屉批量导入学员" do
    sign_in
    visit admin_students_path

    find("label[for='drawer-student-import']").click
    drawer = find("#drawer-student-import", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      fill_in "学员数据", with: "批量学员,男,2013-05-01,7,3,current,三中,初三(1)班,幸福路 2 号,批量家长,13800000000,父亲"
      click_button "开始导入"
    end

    assert_text "新增 1 名学员"
    student = Student.find_by!(name: "批量学员")
    assert_equal "初三(1)班", student.day_school_class_name
    assert_equal "幸福路 2 号", student.address
    assert_equal "批量家长", student.guardians.sole.name
    assert_equal "父亲", student.guardians.sole.relationship
  end

  test "导入结果可以一键复制明细" do
    # 测试环境默认 null_store，明细需要缓存才能从 flash 令牌取回
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    sign_in
    visit admin_students_path

    find("label[for='drawer-student-import']").click
    drawer = find("#drawer-student-import", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      fill_in "学员数据", with: "坏年级学员,男,2013-05-01,99,3,current,三中"
      click_button "开始导入"
    end

    assert_text "1 行未导入"
    assert_button "复制明细"
    click_button "复制明细"

    assert_button "已复制"
  ensure
    Rails.cache = original_cache
  end

  test "编辑学员时可以修改重名序号" do
    sign_in
    visit admin_students_path

    student = students(:student_7_1)
    within("#student-row-#{student.id}") { find("label.btn", text: "编辑").click }
    drawer = find("#drawer-student-edit-#{student.id}", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      fill_in "重名序号", with: "6"
      click_button "保存"
    end

    assert_text "学员信息更新成功"
    assert_equal 6, student.reload.name_seq
    assert_text "序号 6"
  end

  test "新增学员时可以选择推荐人" do
    sign_in
    visit admin_students_path

    find("label[for='drawer-student-new']").click
    drawer = find("#drawer-student-new", visible: :all).ancestor(".drawer-end")

    within(drawer) do
      fill_in "学员名", with: "推荐新生"
      fill_in "联系电话", with: "13900000000"
      select "七年级", from: "年级"
      find("[data-student-picker-target='input']").set("9_学生2")
      find("[data-student-picker-target='results'] button", text: "9_学生2").click
      click_button "保存"
    end

    assert_text "学员创建成功"
    assert_equal students(:student_9_2), Student.find_by!(name: "推荐新生").referrer
  end

  test "学员详情抽屉在一个抽屉里展示档案、班级、成绩与沟通" do
    sign_in
    visit admin_students_path

    student = students(:student_7_1)
    within("#student-row-#{student.id}") { find("label.btn", text: "详情").click }

    drawer = find("#drawer-student-#{student.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "学员信息"
      assert_text "监护人"
      assert_text guardians(:g_1).phone
      assert_no_selector "input[name='student[name]']"
      assert_no_selector "textarea[name='communication_note[student_issue]']"
      assert_text "最近沟通"
      assert_text "本学期在班"
      assert_text "班级信息"
      assert_text "成绩历史"
      assert_text "沟通记录"
      assert_link "班级 2"
      assert_link "成绩 1"
    end
  end

  test "学员详情抽屉展示历史班级" do
    sign_in
    visit admin_students_path

    student = students(:student_7_1)
    within("#student-row-#{student.id}") { find("label.btn", text: "详情").click }

    drawer = find("#drawer-student-#{student.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "班级信息"
      assert_text semester_klasses(:sk_math_1).name
      assert_text semester_klasses(:sk_math_2).name
      assert_text "在班"
      assert_text "当前学期"
    end
  end

  test "学员详情抽屉打开超大沟通登记抽屉登记后关闭保留原详情抽屉" do
    student = students(:student_7_1)
    CommunicationNote.create!(
      student: student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone", student_issue: "电话回访", parent_feedback: "家长反馈：电话回访", school_plan: "学校方案：电话回访", score: 3
    )

    sign_in
    visit admin_students_path

    within("#student-row-#{student.id}") { find("label.btn", text: "详情").click }

    drawer = find("#drawer-student-#{student.id}", visible: :all).ancestor(".drawer-end")
    within(drawer) do
      assert_text "沟通记录"
      assert_text "电话回访"
      assert_no_button "删除"
      assert_link "编辑 / 删除记录"
      assert_no_selector "textarea[name='communication_note[student_issue]']"
      click_button "登记沟通"
    end

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "turbo-frame#communication-workspace-frame", text: "沟通记录"
      assert_selector "input[name='embedded'][value='1']", visible: :all
      click_link "档案与考勤"
      assert_text "学员信息"
      assert_text "班级信息"
      assert_text "最近缺勤 / 请假"
      click_link "成绩"
      assert_text "成绩历史"
      click_link "沟通记录"
      assert_selector "textarea[name='communication_note[student_issue]']"
      fill_in "学生存在的问题", with: "超大抽屉登记沟通"
      click_button "登记沟通"
      assert_text "已添加沟通记录"
      assert_text "超大抽屉登记沟通"
      find("button[aria-label='关闭']").click
    end

    refute find("#communication-workspace-toggle", visible: :all).checked?
    assert find("#drawer-student-#{student.id}", visible: :all).checked?
    within(drawer) do
      assert_text "学员信息"
      assert_text "电话回访"
    end
    assert CommunicationNote.exists?(student: student, student_issue: "超大抽屉登记沟通")
  end
end
