require "test_helper"

class ScoreEntriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    ExamFullScore.create!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100
    )
  end

  test "does not render the mobile tabbar even when the tablet is logged in" do
    sign_in_as users(:one)

    get score_entry_path

    assert_response :success
    assert_select ".m-tabbar", count: 0
  end

  test "shows the pin form without a valid session" do
    get score_entry_path

    assert_response :success
    assert_select "input[name=pin]"
  end

  test "requires unlocking before opening a student form" do
    get score_entry_student_path(students(:student_7_1))

    assert_redirected_to score_entry_path
    assert_match "口令已失效", flash[:alert]
  end

  test "unlock rejects a wrong pin" do
    post unlock_score_entry_path, params: { pin: "0000" }

    assert_redirected_to score_entry_path
    assert_match "口令不正确", flash[:alert]
  end

  test "unlock accepts the campus pin and shows the current exam" do
    unlock!

    follow_redirect!
    assert_response :success
    assert_select ".m-score-exam__name", text: /期中考试/
    assert_select "input[name=name]"
  end

  test "changing the campus pin invalidates an unlocked session" do
    unlock!
    campuses(:campuse_1).update!(score_entry_pin: "5678")

    get score_entry_path

    assert_response :success
    assert_select "input[name=pin]"
  end

  test "shows the closed message when there is no current exam" do
    unlock!
    exams(:exam_current).exam_grade_currents.delete_all

    get score_entry_path

    assert_response :success
    assert_match "当前没有开放的成绩收集", response.body
  end

  test "search only returns in-class students of the exam semester" do
    unlock!

    get score_entry_path, params: { name: "学生" }

    assert_response :success
    assert_select ".m-student-row", count: 1
    assert_match students(:student_7_1).name, response.body
    assert_no_match students(:student_7_2).name, response.body
  end

  test "search marks students that already have scores" do
    unlock!

    get score_entry_path, params: { name: "学生" }

    assert_select ".m-chip", text: "已录入"
  end

  test "student form lists only configured subjects and prefills saved scores" do
    unlock!

    get score_entry_student_path(students(:student_7_1))

    assert_response :success
    assert_select "input[name='scores[1][score]']"
    assert_select "input[type=hidden][name='scores[1][full_score]'][value='100']"
    assert_select "input[name='scores[2][score]']", count: 0
    # 平板也支持手工录入日校单科排名
    assert_select "input[name='scores[1][subject_rank]']"
    assert_match "88", response.body
  end

  test "student form shows no subjects when the exam has no collection config" do
    ExamFullScore.where(exam: exams(:exam_current)).delete_all
    unlock!

    get score_entry_student_path(students(:student_7_1))

    assert_response :success
    assert_select "input[name^='scores[']", count: 0
    assert_match "还没有配置收集科目", response.body
    assert_select "input[type=submit]", count: 0
  end

  test "submit saves the manually entered day-school subject rank" do
    unlock!

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "95", full_score: "100", subject_rank: "4" } }
    }

    assert_redirected_to score_entry_path
    assert_equal 4, exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).subject_rank
  end

  test "locks the full score and hides subjects without a default" do
    ExamFullScore.find_by!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math))
      .update!(full_score: 120)
    # 已经录过英语也要拿掉：没填满分的科目不再出现在表单里
    exam_records(:record_1).exam_scores.create!(subject: subjects(:eng), score: 70, full_score: 100)
    unlock!

    get score_entry_student_path(students(:student_7_1))

    assert_response :success
    assert_select "input[name='scores[1][score]']"
    assert_select "input[type=hidden][name='scores[1][full_score]'][value='120']"
    assert_select "input[name='scores[2][score]']", count: 0
    assert_no_match "m-score-full__option", response.body
    assert_match "满分已由老师预设", response.body
  end

  test "rejects a submission made against an outdated record version" do
    unlock!
    record = exam_records(:record_1)
    token = record.updated_at.iso8601(6)
    record.update_columns(updated_at: record.updated_at + 1.minute)

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "95", full_score: "100" } }, lock_token: token
    }

    assert_response :unprocessable_entity
    assert_match "该学员成绩刚被其他人修改", response.body
    assert_equal BigDecimal("88"), record.reload.exam_scores.find_by(subject_id: 1).score
  end

  test "ignores a tampered full score when the exam has a default" do
    ExamFullScore.find_by!(exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math))
      .update!(full_score: 120)
    unlock!

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "110", full_score: "150" } }
    }

    assert_redirected_to score_entry_path
    record = ExamRecord.find_by!(exam: exams(:exam_current), student: students(:student_7_1))
    assert_equal BigDecimal("120"), record.exam_scores.find_by(subject_id: 1).full_score
  end

  test "rejects a student outside the exam cohort" do
    unlock!

    get score_entry_student_path(students(:student_7_2))

    assert_response :not_found
  end

  test "submit overwrites the existing record" do
    unlock!

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "95", full_score: "100" } },
      total_score: "182", grade_rank: "8"
    }

    assert_redirected_to score_entry_path
    record = exam_records(:record_1).reload
    assert_equal BigDecimal("95"), record.exam_scores.find_by(subject_id: 1).score
    assert_equal BigDecimal("182"), record.total_score
    assert_equal 8, record.grade_rank
  end

  test "submit creates a record when none exists" do
    unlock!
    ExamRecord.where(exam: exams(:exam_current), student: students(:student_7_1)).delete_all

    assert_difference -> { ExamRecord.count }, 1 do
      post submit_score_entry_student_path(students(:student_7_1)), params: {
        scores: { "1" => { score: "90", full_score: "100" } }
      }
    end

    assert_redirected_to score_entry_path
    assert_match "的成绩已保存", flash[:notice]
  end

  test "invalid submission re-renders the form with errors and keeps input" do
    unlock!

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "101", full_score: "100" } }
    }

    assert_response :unprocessable_entity
    assert_match "分数不能大于满分", response.body
    assert_select "input[name='scores[1][score]'][value='101']"
  end

  test "student page redirects when there is no current exam" do
    unlock!
    exams(:exam_current).exam_grade_currents.delete_all

    get score_entry_student_path(students(:student_7_1))

    assert_redirected_to score_entry_path
  end

  test "a historical exam holding the grade pointer is hidden and not submittable" do
    past_exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_previous),
      name: "历史归档考试", grade_ids: [ grades(:grade_7).id ]
    )
    exam_grade_currents(:grade7_current).update!(exam: past_exam)
    unlock!

    get score_entry_path, params: { name: "学生" }
    assert_response :success
    assert_no_match "历史归档考试", response.body
    assert_match "期中考试", response.body

    get score_entry_student_path(students(:student_7_1))
    assert_redirected_to score_entry_path
    assert_match "本年级当前没有开放的成绩收集", flash[:alert]

    assert_no_difference [ "ExamRecord.count", "ExamScore.count" ] do
      post submit_score_entry_student_path(students(:student_7_1)), params: {
        scores: { "1" => { score: "55", full_score: "100" } }
      }
    end
    assert_redirected_to score_entry_path
    assert_equal BigDecimal("88"), exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).score
  end

  test "a next semester exam holding the grade pointer is hidden and not submittable" do
    next_exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_next),
      name: "下学期摸底考", grade_ids: [ grades(:grade_7).id ]
    )
    exam_grade_currents(:grade7_current).update!(exam: next_exam)
    unlock!

    get score_entry_path, params: { name: "学生" }
    assert_response :success
    assert_no_match "下学期摸底考", response.body

    get score_entry_student_path(students(:student_7_1))
    assert_redirected_to score_entry_path
    assert_match "本年级当前没有开放的成绩收集", flash[:alert]

    post submit_score_entry_student_path(students(:student_7_1)), params: {
      scores: { "1" => { score: "60", full_score: "100" } }
    }
    assert_redirected_to score_entry_path
    assert_equal BigDecimal("88"), exam_records(:record_1).reload.exam_scores.find_by(subject_id: 1).score
  end

  test "students enter the current exam of their own grade" do
    create_grade8_class_with_student
    grade8_exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "八年级月考", grade_ids: [ grades(:grade_8).id ]
    )
    ExamFullScore.create!(
      exam: grade8_exam, grade: grades(:grade_8), subject: subjects(:math), full_score: 100
    )
    grade8_exam.activate!

    unlock!
    get score_entry_path, params: { name: "8_学生1" }

    assert_response :success
    assert_match students(:student_8_1).name, response.body
    assert_equal grade8_exam, Exam.current_for(campuses(:campuse_1).id, grades(:grade_8).id)

    get score_entry_student_path(students(:student_8_1))
    assert_response :success
    assert_select "input[name='scores[1][score]']"
  end

  private
    def create_grade8_class_with_student
      klass = SemesterKlass.create!(
        campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        grade: grades(:grade_8), subject: subjects(:math), teacher: teachers(:math_teacher_1),
        genre: "TG", phase: 1, seq: 1, times: 16
      )
      KlassStudent.create!(semester_klass: klass, student: students(:student_8_1), status: "in")
      klass
    end

    def unlock!(pin = "1234")
      post unlock_score_entry_path, params: { pin: pin }
    end
end
