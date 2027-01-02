require "test_helper"

class Admin::ExamsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists exams and the current exam" do
    get admin_exams_path

    assert_response :success
    assert_select "h1", text: "成绩收集"
    assert_match exams(:exam_current).name, response.body
    assert_match exams(:exam_previous).name, response.body
    assert_select ".score-entry-qr svg"
    assert_select "th", text: "已录", count: 1
    assert_select "th", text: "类型", count: 1
    assert_match "期中", response.body
    assert_match /已录\s+\d+\s*\/\s*\d+\s*人/, response.body
    assert_match /完成率\s+\d+(\.\d+)?%/, response.body
    assert_no_match /\d+(\.\d+)?%>/, response.body
  end

  test "create adds an exam and makes it current" do
    assert_difference -> { Exam.count }, 1 do
      post admin_exams_path, params: {
        exam: { name: "月考", exam_type: "monthly", semester_id: semesters(:semester_current).id, current: "1" }
      }
    end

    assert_redirected_to admin_exams_path
    exam = Exam.find_by!(name: "月考")
    assert_equal "monthly", exam.exam_type
    assert exam.current?
    assert_not exams(:exam_current).reload.current?
  end

  test "create rejects a blank name" do
    assert_no_difference -> { Exam.count } do
      post admin_exams_path, params: { exam: { name: "", semester_id: semesters(:semester_current).id } }
    end

    assert_redirected_to admin_exams_path
    assert_match "考试创建失败", flash[:alert]
  end

  test "activate sets the selected current-semester exam current" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "月考", grade_ids: [ 7, 8, 9 ]
    )

    patch activate_admin_exam_path(exam)

    assert_redirected_to admin_exams_path
    assert exam.reload.current?
    assert_not exams(:exam_current).reload.current?
  end

  test "activate rejects an exam from a locked historical semester" do
    patch activate_admin_exam_path(exams(:exam_previous))

    assert_redirected_to admin_exams_path
    assert_match "已锁定只读", flash[:alert]
    assert exams(:exam_current).reload.current?
  end

  test "update renames an exam and changes its type" do
    patch admin_exam_path(exams(:exam_current)), params: {
      exam: { name: "改名考试", exam_type: "final", semester_id: semesters(:semester_current).id }
    }

    assert_redirected_to admin_exams_path
    assert_equal "改名考试", exams(:exam_current).reload.name
    assert_equal "final", exams(:exam_current).reload.exam_type
  end

  test "update and destroy reject exams outside the current semester" do
    patch admin_exam_path(exams(:exam_previous)), params: { exam: { name: "历史改名" } }
    assert_redirected_to admin_exams_path
    assert_match "只能修改当前学期的考试", flash[:alert]
    assert_equal "期末考试", exams(:exam_previous).reload.name

    assert_no_difference -> { Exam.count } do
      delete admin_exam_path(exams(:exam_previous))
    end
    assert_match "只能修改当前学期的考试", flash[:alert]
  end

  test "destroy removes the exam with its scores" do
    assert_difference -> { Exam.count }, -1 do
      assert_difference -> { ExamRecord.count }, -1 do
        delete admin_exam_path(exams(:exam_current))
      end
    end

    assert_redirected_to admin_exams_path
  end

  test "update_pin saves and clears the campus pin" do
    patch update_pin_admin_exams_path, params: { score_entry_pin: "5678" }

    assert_redirected_to admin_exams_path
    assert_equal "5678", campuses(:campuse_1).reload.score_entry_pin

    patch update_pin_admin_exams_path, params: { score_entry_pin: "" }

    assert_nil campuses(:campuse_1).reload.score_entry_pin
  end

  test "update_pin rejects a non-numeric pin" do
    patch update_pin_admin_exams_path, params: { score_entry_pin: "abcd" }

    assert_redirected_to admin_exams_path
    assert_match "口令保存失败", flash[:alert]
    assert_equal "1234", campuses(:campuse_1).reload.score_entry_pin
  end

  test "managers can view the exam list but cannot manage exams" do
    sign_in_as users(:two)

    get admin_exams_path
    assert_response :success

    patch update_pin_admin_exams_path, params: { score_entry_pin: "9999" }
    assert_redirected_to root_path
    assert_match "只有超级管理员", flash[:alert]
  end

  test "grade directors can view the exam list" do
    sign_in_as create_grade_director

    get admin_exams_path
    assert_response :success
    assert_select "a[title='成绩收集']"
  end

  test "grade directors see progress rates instead of student counts on the exam list" do
    sign_in_as create_grade_director

    get admin_exams_path

    assert_response :success
    assert_no_match "已录", response.body
    assert_match /完成率\s+\d+(\.\d+)?%/, response.body
    assert_no_match /\d+(\.\d+)?%>/, response.body
    assert_select "th", text: "进度", count: 1
    assert_select "td", text: /\d+(\.\d+)?%/, minimum: 1
  end

  test "grade directors only see exams covering their grades" do
    other_grade_exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "八年级月考", grade_ids: [ grades(:grade_8).id ]
    )
    sign_in_as create_grade_director

    get admin_exams_path

    assert_response :success
    assert_match exams(:exam_current).name, response.body
    assert_no_match other_grade_exam.name, response.body
  end

  test "grade directors create an exam covering only their grades" do
    sign_in_as create_grade_director

    assert_difference -> { Exam.count }, 1 do
      post admin_exams_path, params: {
        exam: { name: "七年级月考", semester_id: semesters(:semester_current).id, current: "1" }
      }
    end

    exam = Exam.find_by!(name: "七年级月考")
    assert_equal [ grades(:grade_7).id ], exam.covered_grade_ids
    assert exam.current_for?(grades(:grade_7).id)
    assert_not exam.current_for?(grades(:grade_8).id)
  end

  test "grade directors cannot manage exams outside their grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "八年级月考", grade_ids: [ grades(:grade_8).id ]
    )

    sign_in_as create_grade_director

    patch activate_admin_exam_path(exam)
    assert_redirected_to admin_exams_path
    assert_match "无权限管理该考试", flash[:alert]
    assert_not exam.reload.current?

    assert_no_difference -> { Exam.count } do
      delete admin_exam_path(exam)
    end
  end

  test "grade directors can activate an exam covering their grades" do
    exam = Exam.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      name: "七年级月考", grade_ids: [ grades(:grade_7).id ]
    )

    sign_in_as create_grade_director
    patch activate_admin_exam_path(exam)

    assert_redirected_to admin_exams_path
    assert_equal exam, Exam.current_for(campuses(:campuse_1).id, grades(:grade_7).id)
    # 其他年级的当前考试不受影响
    assert_equal exams(:exam_current), Exam.current_for(campuses(:campuse_1).id, grades(:grade_8).id)
  end

  test "managers cannot create exams" do
    sign_in_as users(:two)

    assert_no_difference -> { Exam.count } do
      post admin_exams_path, params: {
        exam: { name: "月考", semester_id: semesters(:semester_current).id }
      }
    end

    assert_redirected_to admin_exams_path
    assert_match "无权限新建考试", flash[:alert]
  end

  private
    def create_grade_director
      user = User.create!(name: "成绩主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
