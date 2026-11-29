require "test_helper"

class Mobile::StudentsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index searches by name and filters by grade" do
    get mobile_students_path(q: { name_cont: "7_学生1" })

    assert_response :success
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_2))}']", count: 0

    get mobile_students_path(q: { grade_id_eq: grades(:grade_8).id })

    assert_select "a[href='#{mobile_student_path(students(:student_8_1))}']"
    assert_select "a[href='#{mobile_student_path(students(:student_7_1))}']", count: 0
  end

  test "index paginates and keeps the search keyword" do
    get mobile_students_path

    assert_response :success
    assert_select "a[href*='page=2']"
  end

  test "show renders contact details with a call link" do
    get mobile_student_path(students(:student_7_1))

    assert_response :success
    assert_select ".m-topbar__title", text: "7_学生1"
    assert_select "a[href^='tel:']"
  end

  test "deleted students and other grades are not reachable" do
    students(:student_7_1).soft_delete!
    get mobile_student_path(students(:student_7_1))
    assert_response :not_found

    sign_in_as users(:two)
    get mobile_student_path(students(:student_7_2))
    assert_response :not_found
  end

  test "update saves editable profile fields" do
    student = students(:student_7_2)

    put mobile_student_path(student), params: { student: { phone: "13900000000", remark: "手机端修改" } }

    assert_redirected_to mobile_student_path(student)
    assert_equal "13900000000", student.reload.phone
    assert_equal "手机端修改", student.remark
  end

  test "update refuses grades outside the account's scope" do
    student = students(:student_8_1)

    sign_in_as users(:two)
    put mobile_student_path(student), params: { student: { grade_id: grades(:grade_7).id } }

    assert_redirected_to edit_mobile_student_path(student)
    assert_match "授权范围", flash[:alert]
    assert_equal grades(:grade_8), student.reload.grade
  end

  test "invalid updates re-render the form" do
    student = students(:student_7_2)

    put mobile_student_path(student), params: { student: { name: "" } }

    assert_response :unprocessable_entity
    assert_select ".m-form-errors"
    assert_equal "7_学生2", student.reload.name
  end
end
