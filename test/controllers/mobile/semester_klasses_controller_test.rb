require "test_helper"

class Mobile::SemesterKlassesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists only current semester classes" do
    get mobile_semester_klasses_path

    assert_response :success
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_2))}']"
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_1))}']", count: 0
  end

  test "index hides grades the account cannot manage" do
    sign_in_as users(:two)

    get mobile_semester_klasses_path

    assert_response :success
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_2))}']", count: 0
    assert_match "当前学期还没有班级", response.body
  end

  test "attendance defaults to the latest started course" do
    sk = semester_klasses(:sk_math_2)
    sk.courses.find_by!(seq: 1).start!
    sk.courses.find_by!(seq: 2).start!

    get attendance_mobile_semester_klass_path(sk)

    assert_response :success
    assert_select ".m-tab--active", text: /第2课/
  end

  test "attendance honors course_id and falls back for unstarted courses" do
    sk = semester_klasses(:sk_math_2)
    first = sk.courses.find_by!(seq: 1)
    second = sk.courses.find_by!(seq: 2)
    first.start!
    second.start!

    get attendance_mobile_semester_klass_path(sk, course_id: first.id)
    assert_select ".m-tab--active", text: /第1课/

    third = sk.courses.find_by!(seq: 3)
    get attendance_mobile_semester_klass_path(sk, course_id: third.id)
    assert_select ".m-tab--active", text: /第2课/
  end

  test "attendance shows an empty state before any course starts" do
    get attendance_mobile_semester_klass_path(semester_klasses(:sk_math_2))

    assert_response :success
    assert_match "本班尚未开课", response.body
  end

  test "attendance rejects another semester's class" do
    get attendance_mobile_semester_klass_path(semester_klasses(:sk_math_1))

    assert_response :not_found
  end

  test "class pages redirect to the workbench when the campus has no semester" do
    Semester.where(campuse: campuses(:campuse_1)).destroy_all

    get mobile_semester_klasses_path

    assert_redirected_to mobile_root_path
    assert_match "请先在电脑端创建学期", flash[:alert]
  end
end
