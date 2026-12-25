require "application_system_test_case"

class ExamScoreWorkspaceTest < ApplicationSystemTestCase
  setup do
    sign_in
    @exam = exams(:exam_current)
    @student = students(:student_7_1)
    ExamFullScore.create!(
      exam: @exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100
    )
    CommunicationNote.create!(
      student: @student, campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "成绩登记前已有沟通", parent_feedback: "家长已有反馈", school_plan: "学校已有方案", score: 3
    )
  end

  test "成绩页登记抽屉可同时登记成绩与沟通并保留已填内容" do
    visit admin_exam_scores_path(@exam)

    within("tr#exam_score_row_#{@student.id}") { click_button "登记" }

    mega = find("#communication-workspace-toggle", visible: :all).ancestor(".drawer-end")
    within(mega) do
      assert_selector "turbo-frame#exam-score-drawer-frame-#{@student.id} input[name='scores[1][score]']", wait: 5
      assert_text "本场成绩登记"
      assert_text "成绩登记前已有沟通"
      click_link "成绩"
      assert_text "成绩历史"

      find("input[name='scores[1][score]']").set("95")
      fill_in "学生存在的问题", with: "同一抽屉登记沟通"
      click_button "保存成绩"

      assert_text "已更新 #{@student.name} 的成绩"
      assert find("#communication-workspace-toggle", visible: :all).checked?
      assert_equal 95.to_d, find("input[name='scores[1][score]']").value.to_d
      assert_field "学生存在的问题", with: "同一抽屉登记沟通"

      find("input[name='scores[1][score]']").set("88")
      click_button "登记沟通"

      assert_text "已添加沟通记录"
      assert_text "同一抽屉登记沟通"
      assert_selector "turbo-frame#exam-score-drawer-frame-#{@student.id} input[name='scores[1][score]']", wait: 5
      assert_equal 88.to_d, find("input[name='scores[1][score]']").value.to_d
      assert_text "本场成绩登记"
      assert_equal 95.to_d, ExamRecord.find_by!(exam: @exam, student: @student).exam_scores.find_by!(subject: subjects(:math)).score

      click_button "保存成绩"
      assert_text "已更新 #{@student.name} 的成绩"
      assert_equal 88.to_d, find("input[name='scores[1][score]']").value.to_d
    end

    record = ExamRecord.find_by!(exam: @exam, student: @student)
    assert_equal 88.to_d, record.exam_scores.find_by!(subject: subjects(:math)).score
    assert CommunicationNote.exists?(student: @student, student_issue: "同一抽屉登记沟通")
  end
end
