require "test_helper"

class RequestContextTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "班级列表默认当前学期，可通过学期筛选查看其它学期" do
    get admin_semester_klasses_path
    assert_response :success
    assert_match semester_klasses(:sk_math_2).name, response.body
    assert_no_match semester_klasses(:sk_math_1).name, response.body

    get admin_semester_klasses_path(q: { semester_id_eq: semesters(:semester_previous).id })
    assert_response :success
    assert_match semester_klasses(:sk_math_1).name, response.body
    assert_no_match semester_klasses(:sk_math_2).name, response.body
  end

  test "其它学期的班级可以直接按 id 打开详情" do
    get admin_semester_klass_path(semester_klasses(:sk_math_1))

    assert_response :success
  end

  test "切换校区后班级列表按校区过滤" do
    other = Campuse.create!(name: "第二校区", school: schools(:school_1))
    UserCampuse.create!(user: users(:one), school: schools(:school_1), campuse: other, role: "admin", grade_ids: [ "7" ])
    other_semester = other.semesters.create!(name: "第二校区学期", seq: 1)
    other_sk = SemesterKlass.create!(
      campuse: other, subject: subjects(:math), teacher: teachers(:math_teacher_2),
      semester: other_semester, grade: grades(:grade_7), genre: "JY", seq: 55, times: 2
    )

    get switch_thread_campuse_admin_school_campuse_path(schools(:school_1), other), headers: { "HTTP_REFERER" => root_path }
    assert_redirected_to root_path

    get admin_semester_klasses_path
    assert_response :success
    assert_match other_sk.name, response.body
    assert_no_match semester_klasses(:sk_math_2).name, response.body
  end
end

class ManagerScopeTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:two) }

  test "管理员只能看到授权年级的学员" do
    get admin_student_follow_ups_path

    assert_response :success
    assert_match students(:student_8_1).name, response.body
    assert_no_match students(:student_7_2).name, response.body
  end
end
