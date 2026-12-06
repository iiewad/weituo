require "test_helper"

class Admin::ExamFullScoresControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { sign_in_as users(:one) }

  test "show renders the grade and subject matrix" do
    get admin_exam_full_scores_path(exams(:exam_current))

    assert_response :success
    assert_select "h1", text: "收集配置"
    assert_select "input[name='full_scores[#{grades(:grade_7).id}][#{subjects(:math).id}]']"
    assert_select "input[name='full_scores[#{grades(:grade_8).id}][#{subjects(:eng).id}]']"
    # 每格可以勾选是否记录单科排名
    assert_select "input[type=checkbox][name='ranked[#{grades(:grade_7).id}][#{subjects(:math).id}]']"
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

    assert_match "收集配置保存失败", flash[:alert]
    assert_equal 0, ExamFullScore.where(exam_id: exams(:exam_current).id).count
  end

  test "update rejects a non-positive full score and keeps the old rows" do
    ExamFullScore.create!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100)

    patch admin_exam_full_scores_path(exams(:exam_current)), params: { full_scores: {
      grades(:grade_7).id => { subjects(:math).id => "0" }
    } }

    assert_redirected_to admin_exam_full_scores_path(exams(:exam_current))
    assert_match "收集配置保存失败", flash[:alert]
    assert_equal BigDecimal("100"), exams(:exam_current).reload.full_score_for(grades(:grade_7).id, subjects(:math).id)
  end

  test "update saves the rank checkbox and recalculates existing ranks" do
    patch admin_exam_full_scores_path(exams(:exam_current)), params: {
      full_scores: { grades(:grade_7).id => { subjects(:math).id => "100" } },
      ranked: { grades(:grade_7).id => { subjects(:math).id => "1" } }
    }

    assert_redirected_to admin_exam_full_scores_path(exams(:exam_current))
    config = ExamFullScore.find_by!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math)
    )
    assert config.ranked?
    perform_enqueued_jobs only: ExamScoreRankJob
    assert_equal 1, exam_scores(:score_1).reload.subject_rank

    patch admin_exam_full_scores_path(exams(:exam_current)), params: {
      full_scores: { grades(:grade_7).id => { subjects(:math).id => "100" } },
      ranked: { grades(:grade_7).id => { subjects(:math).id => "" } }
    }

    config = ExamFullScore.find_by!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math)
    )
    assert_not config.ranked?
    perform_enqueued_jobs only: ExamScoreRankJob
    assert_nil exam_scores(:score_1).reload.subject_rank
  end

  test "managers cannot configure full scores" do
    sign_in_as users(:two)

    get admin_exam_full_scores_path(exams(:exam_current))
    assert_redirected_to admin_exams_path
    assert_match "无权限管理该考试", flash[:alert]
  end

  test "grade directors only see and save their own grades" do
    sign_in_as create_grade_director

    get admin_exam_full_scores_path(exams(:exam_current))
    assert_response :success
    assert_select "input[name='full_scores[#{grades(:grade_7).id}][#{subjects(:math).id}]']"
    assert_select "input[name='full_scores[#{grades(:grade_8).id}][#{subjects(:math).id}]']", count: 0

    # 其他年级已配好的配置不会被这次保存删掉
    ExamFullScore.create!(
      exam: exams(:exam_current), grade: grades(:grade_8), subject: subjects(:math), full_score: 150
    )

    patch admin_exam_full_scores_path(exams(:exam_current)), params: {
      full_scores: {
        grades(:grade_7).id => { subjects(:math).id => "120" },
        grades(:grade_8).id => { subjects(:math).id => "999" }
      }
    }

    assert_redirected_to admin_exam_full_scores_path(exams(:exam_current))
    exam = exams(:exam_current).reload
    assert_equal BigDecimal("120"), exam.full_score_for(grades(:grade_7).id, subjects(:math).id)
    assert_equal BigDecimal("150"), exam.full_score_for(grades(:grade_8).id, subjects(:math).id)
  end

  test "grade directors cannot open configs for exams outside their grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "八年级月考", grade_ids: [ grades(:grade_8).id ]
    )

    sign_in_as create_grade_director

    get admin_exam_full_scores_path(exam)
    assert_redirected_to admin_exams_path
    assert_match "无权限管理该考试", flash[:alert]
  end

  private
    def create_grade_director
      user = User.create!(name: "满分主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
