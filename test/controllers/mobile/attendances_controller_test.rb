require "test_helper"

class Mobile::AttendancesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "mark renders the mobile row through a turbo stream replace" do
    attendance = prepared_attendance

    put mark_mobile_semester_klass_course_attendance_path(attendance.course.semester_klass, attendance.course, attendance, status: "absent"),
      as: :turbo_stream

    assert_response :success
    assert_match %(action="replace"), response.body
    assert_match %(target="klass_student_#{attendance.klass_student_id}"), response.body
    assert_match "m-attendance-row", response.body
    assert_no_match "<tr", response.body
    assert_equal "absent", attendance.reload.status
  end

  test "quit redirects back to the mobile attendance page" do
    attendance = prepared_attendance

    put mark_mobile_semester_klass_course_attendance_path(attendance.course.semester_klass, attendance.course, attendance, status: "quit")

    assert_redirected_to attendance_mobile_semester_klass_path(
      attendance.course.semester_klass, course_id: attendance.course_id
    )
    assert_equal "quit", attendance.reload.status
    assert_equal "out", klass_students(:ks_2).reload.status
  end

  test "unstarted courses cannot be marked" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_2))

    put mark_mobile_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")

    assert_redirected_to attendance_mobile_semester_klass_path(sk, course_id: course.id)
    assert_match "尚未开课", flash[:alert]
    assert_equal "normal", attendance.reload.status
  end

  test "unknown statuses are rejected" do
    attendance = prepared_attendance

    put mark_mobile_semester_klass_course_attendance_path(attendance.course.semester_klass, attendance.course, attendance, status: "transfer")

    assert_redirected_to attendance_mobile_semester_klass_path(
      attendance.course.semester_klass, course_id: attendance.course_id
    )
    assert_match "转出请在转出抽屉中选择目标班级", flash[:alert]
  end

  test "mark refuses a historical semester class through the inherited guard" do
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id)

    put mark_mobile_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")

    assert_redirected_to mobile_root_path
    assert_match "历史学期已锁定", flash[:alert]
    assert_not_equal "absent", attendance.reload.status
  end

  test "accounts cannot mark classes of unauthorized grades" do
    attendance = prepared_attendance

    sign_in_as users(:two)

    put mark_mobile_semester_klass_course_attendance_path(attendance.course.semester_klass, attendance.course, attendance, status: "absent")

    assert_response :not_found
    assert_equal "normal", attendance.reload.status
  end

  private
    def prepared_attendance
      course = semester_klasses(:sk_math_2).courses.find_by!(seq: 1)
      course.start!
      course.attendances.find_by!(klass_student_id: klass_students(:ks_2).id)
    end
end
