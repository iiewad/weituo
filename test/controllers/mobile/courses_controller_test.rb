require "test_helper"

class Mobile::CoursesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "starts the next course and returns to its attendance page" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    put start_mobile_semester_klass_course_path(sk, course)

    assert_redirected_to attendance_mobile_semester_klass_path(sk, course_id: course.id)
    assert_match "第 1 课考勤已开始", flash[:notice]
    assert course.reload.started?
    assert course.attendances.exists?(klass_student: klass_students(:ks_2))
  end

  test "refuses to start a course while an earlier one is unstarted" do
    sk = semester_klasses(:sk_math_2)
    second = sk.courses.find_by!(seq: 2)

    put start_mobile_semester_klass_course_path(sk, second)

    assert_redirected_to attendance_mobile_semester_klass_path(sk, course_id: second.id)
    assert_match "请先开第 1 课", flash[:alert]
    assert_not second.reload.started?
  end

  test "does not start courses of unauthorized grades" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)

    sign_in_as users(:two)

    put start_mobile_semester_klass_course_path(sk, course)

    assert_response :not_found
    assert_not course.reload.started?
  end
end
