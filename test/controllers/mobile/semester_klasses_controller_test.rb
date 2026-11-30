require "test_helper"

class Mobile::SemesterKlassesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists only current semester classes" do
    get mobile_semester_klasses_path

    assert_response :success
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_2))}']"
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_1))}']", count: 0
  end

  test "index filters classes by subject and teacher" do
    english = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      genre: "TG", seq: 1, times: 1
    )
    math = semester_klasses(:sk_math_2)

    get mobile_semester_klasses_path(filter: { subject_id: subjects(:eng).id })
    assert_select "a[href='#{attendance_mobile_semester_klass_path(english)}']"

    get mobile_semester_klasses_path(filter: { teacher_id: teachers(:math_teacher_1).id })
    assert_select "a[href='#{attendance_mobile_semester_klass_path(math)}']"
    assert_select "a[href='#{attendance_mobile_semester_klass_path(english)}']", count: 0
  end

  test "index filters classes by grade and keeps other chips" do
    SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_8), subject: subjects(:eng), teacher: teachers(:eng_teacher_1),
      genre: "TG", seq: 1, times: 1
    )

    get mobile_semester_klasses_path(filter: { grade_id: grades(:grade_7).id })

    assert_response :success
    assert_select "a[href='#{mobile_semester_klasses_path(filter: { grade_id: grades(:grade_7).id, subject_id: subjects(:math).id })}']"
  end

  test "unknown filter values are ignored" do
    get mobile_semester_klasses_path(filter: { grade_id: 999_999 })

    assert_response :success
    assert_select "a[href='#{attendance_mobile_semester_klass_path(semester_klasses(:sk_math_2))}']"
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

  test "attendance offers the first course before anything starts" do
    sk = semester_klasses(:sk_math_2)

    get attendance_mobile_semester_klass_path(sk)

    assert_response :success
    assert_match "本班还没有已开课的课次", response.body
    assert_select ".m-open-course .weui-btn", text: "开课"
    assert_select ".m-open-course form[action='#{start_mobile_semester_klass_course_path(sk, sk.courses.find_by!(seq: 1))}']"
  end

  test "attendance offers only the next unstarted course" do
    sk = semester_klasses(:sk_math_2)
    first = sk.courses.find_by!(seq: 1)
    first.start!

    get attendance_mobile_semester_klass_path(sk)

    assert_response :success
    assert_select ".m-open-course .m-card__title", text: /第 2 课/
    assert_select "form[action='#{start_mobile_semester_klass_course_path(sk, first)}']", count: 0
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

  test "attendance queries do not scale with rows" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!

    baseline = count_queries { get attendance_mobile_semester_klass_path(sk) }
    assert_response :success

    (2..6).each do |index|
      student = students(:"student_7_#{index}")
      klass_student = KlassStudent.create!(semester_klass: sk, student:, status: "in")
      Attendance.create!(course:, klass_student:, status: "normal")
    end

    expanded = count_queries { get attendance_mobile_semester_klass_path(sk) }
    assert_response :success
    assert_operator expanded - baseline, :<=, 4, "新增考勤行不应带来按行查询"
  end

  private
    def count_queries
      queries = 0
      test_thread = Thread.current
      callback = ->(_name, _start, _finish, _id, payload) {
        if Thread.current == test_thread && !payload[:name].in?([ "SCHEMA", "TRANSACTION" ])
          queries += 1
        end
      }

      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
      queries
    end
end
