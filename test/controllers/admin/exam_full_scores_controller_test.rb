require "test_helper"

class Admin::ExamFullScoresControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "show renders the grade and subject matrix" do
    get admin_exam_full_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "h1", text: "默认满分"
    assert_select "input[name='full_scores[#{grades(:grade_7).id}][#{subjects(:math).id}]']"
    assert_select "input[name='full_scores[#{grades(:grade_8).id}][#{subjects(:eng).id}]']"
  end

  test "show prefills the saved defaults" do
    ExamFullScore.create!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 120)

    get admin_exam_full_scores_path(exams(:exam_current))

    assert_select "input[name='full_scores[#{grades(:grade_7).id}][#{subjects(:math).id}]'][value='120']"
  end

  test "update saves defaults and drops cells left blank" do
    ExamFullScore.create!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:eng), full_score: 100)

    patch admin_exam_full_scores_path(exams(:exam_current)), params: {
      full_scores: {
        grades(:grade_7).id => { subjects(:math).id => "120", subjects(:eng).id => "" },
        grades(:grade_8).id => { subjects(:math).id => "150" }
      },
      converted_full_scores: {
        grades(:grade_7).id => { subjects(:math).id => "150" }
      }
    }

    assert_redirected_to admin_exam_full_scores_path(exams(:exam_current))
    exam = exams(:exam_current).reload
    assert_equal BigDecimal("120"), exam.full_score_for(grades(:grade_7).id, subjects(:math).id)
    assert_equal BigDecimal("150"), exam.converted_full_score_for(grades(:grade_7).id, subjects(:math).id)
    assert_equal BigDecimal("150"), exam.full_score_for(grades(:grade_8).id, subjects(:math).id)
    assert_nil exam.converted_full_score_for(grades(:grade_8).id, subjects(:math).id)
    assert_nil exam.full_score_for(grades(:grade_7).id, subjects(:eng).id)
  end

  test "converted full score is optional but must be positive" do
    patch admin_exam_full_scores_path(exams(:exam_current)), params: {
      full_scores: { grades(:grade_7).id => { subjects(:math).id => "100" } },
      converted_full_scores: { grades(:grade_7).id => { subjects(:math).id => "0" } }
    }

    assert_match "默认满分保存失败", flash[:alert]
    assert_equal 0, ExamFullScore.where(exam_id: exams(:exam_current).id).count
  end

  test "update rejects a non-positive full score and keeps the old rows" do
    ExamFullScore.create!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    patch admin_exam_full_scores_path(exams(:exam_current)), params: { full_scores: {
      grades(:grade_7).id => { subjects(:math).id => "0" }
    } }

    assert_redirected_to admin_exam_full_scores_path(exams(:exam_current))
    assert_match "默认满分保存失败", flash[:alert]
    assert_equal BigDecimal("100"), exams(:exam_current).reload.full_score_for(grades(:grade_7).id, subjects(:math).id)
  end

  test "only super admins can configure full scores" do
    sign_in_as users(:two)

    get admin_exam_full_scores_path(exams(:exam_current))
    assert_redirected_to root_path
    assert_match "只有超级管理员", flash[:alert]
  end
end
