require "test_helper"

class Admin::TeachersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index keeps the filter state after searching" do
    get admin_teachers_path(q: { name_cont: "张", subject_id_eq: subjects(:math).id })

    assert_response :success
    assert_select "input[name='q[name_cont]'][value='张']"
    assert_select "select[name='q[subject_id_eq]'] option[selected][value='#{subjects(:math).id}']"
  end

  test "pagination keeps the filter params" do
    30.times do |index|
      Teacher.create!(name: "分页教师#{index}", campuse: campuses(:campuse_1), subject: subjects(:math))
    end

    get admin_teachers_path(q: { subject_id_eq: subjects(:math).id })

    link = css_select("a[href*='page=2']").first
    assert link, "应出现下一页链接"
    assert_includes link["href"], "subject_id_eq"
  end

  test "index sets thread context through AdminController" do
    get admin_teachers_path

    assert_response :success
    assert_equal campuses(:campuse_1).id, session[:current_campuse_id]
  end

  test "index only lists teachers in the current campus" do
    other = Campuse.create!(name: "第二校区", school: schools(:school_1))
    other_subject = other.subjects.create!(name: "数学", code: "MATH")
    Teacher.create!(name: "别区老师", subject: other_subject, campuse: other)

    get admin_teachers_path

    assert_response :success
    assert_select "tbody tr", count: 5
    assert_no_match "别区老师", response.body
  end

  test "index filters by name" do
    get admin_teachers_path, params: { q: { name_cont: "张" } }

    assert_response :success
    assert_select "tbody tr", count: 1
    assert_select "tbody tr span.font-medium", text: "张"
  end

  test "index filters by subject" do
    get admin_teachers_path, params: { q: { subject_id_eq: subjects(:math).id } }

    assert_response :success
    assert_select "tbody tr", count: 3
  end

  test "archive hides the teacher from the default list" do
    teacher = teachers(:math_teacher_1)

    patch archive_admin_teacher_path(teacher)

    assert_redirected_to admin_teachers_path
    assert teacher.reload.archived?

    get admin_teachers_path
    assert_select "tbody tr span.font-medium", text: teacher.name, count: 0
    assert_select "select#teacher_status option[selected][value='active']"
  end

  test "archived teachers are listed under the archived filter and can be restored" do
    teacher = teachers(:math_teacher_1)
    teacher.archive!

    get admin_teachers_path(status: "archived")

    assert_response :success
    assert_select "tbody tr", text: /#{teacher.name}/
    assert_select "span.badge", text: "已存档"

    patch restore_admin_teacher_path(teacher), params: { status: "archived" }

    assert_redirected_to admin_teachers_path(status: "archived")
    assert_not teacher.reload.archived?

    get admin_teachers_path
    assert_select "tbody tr", text: /#{teacher.name}/
  end

  test "import creates teachers from pasted text" do
    assert_difference -> { Teacher.count }, 2 do
      post import_admin_teachers_path, params: {
        teachers_text: "数学,导入老师甲,13800000001\n英语,导入老师乙,"
      }
    end

    assert_redirected_to admin_teachers_path
    assert_match "新增 2 名教师", flash[:notice]
    assert Teacher.exists?(name: "导入老师甲", subject: subjects(:math), phone: "13800000001")
    assert Teacher.exists?(name: "导入老师乙", subject: subjects(:eng))
  end

  test "import skips unknown subjects and existing teachers" do
    post import_admin_teachers_path, params: {
      teachers_text: "物理,物理老师,138\n数学,#{teachers(:math_teacher_1).name},123"
    }

    assert_redirected_to admin_teachers_path
    assert_match "没有新增教师", flash[:alert]
  end

  test "import requires pasted text" do
    post import_admin_teachers_path, params: { teachers_text: "  " }

    assert_redirected_to admin_teachers_path
    assert_match "请粘贴", flash[:alert]
  end

  test "create" do
    assert_difference -> { Teacher.count }, 1 do
      post admin_teachers_path, params: { teacher: { name: "新老师", phone: "123", subject_id: subjects(:math).id } }
    end
    assert_redirected_to admin_teachers_path
  end

  test "create saves the optional entry date" do
    post admin_teachers_path, params: { teacher: { name: "入职老师", subject_id: subjects(:math).id, entry_date: "2026-09-01" } }

    assert_equal Date.new(2026, 9, 1), Teacher.find_by!(name: "入职老师").entry_date
  end

  test "create saves grade and genre grants" do
    post admin_teachers_path, params: { teacher: {
      name: "权限老师", subject_id: subjects(:math).id,
      grade_ids: [ "", grades(:grade_7).id.to_s ], genre_ids: [ "TG", "JY" ]
    } }

    teacher = Teacher.find_by!(name: "权限老师")
    assert_equal [ grades(:grade_7).id ], teacher.grade_ids
    assert_equal [ "TG", "JY" ], teacher.genre_ids
  end

  test "update replaces grants and blank checkboxes clear them" do
    teacher = teachers(:teacher_7_tg)

    put admin_teacher_path(teacher), params: { teacher: {
      name: teacher.name, subject_id: teacher.subject_id,
      grade_ids: [ grades(:grade_8).id.to_s ], genre_ids: [ "TG" ]
    } }
    assert_equal [ grades(:grade_8).id ], teacher.reload.grade_ids

    put admin_teacher_path(teacher), params: { teacher: {
      name: teacher.name, subject_id: teacher.subject_id,
      grade_ids: [ "" ], genre_ids: [ "" ]
    } }

    assert_redirected_to admin_teachers_path
    assert_empty teacher.reload.grade_ids
    assert_empty teacher.genre_ids
    assert_match "教师更新成功", flash[:notice]
  end

  test "create rejects grants outside the campus or unknown genres" do
    assert_no_difference -> { Teacher.count } do
      post admin_teachers_path, params: { teacher: {
        name: "坏权限老师", subject_id: subjects(:math).id,
        grade_ids: [ "999999" ], genre_ids: [ "XX" ]
      } }
    end

    assert_match "教师创建失败", flash[:alert]
  end

  test "create leaves the entry date blank when omitted" do
    post admin_teachers_path, params: { teacher: { name: "未填日期老师", subject_id: subjects(:math).id } }

    assert_nil Teacher.find_by!(name: "未填日期老师").entry_date
  end

  test "create always uses the current campus regardless of submitted campuse_id" do
    other = Campuse.create!(name: "第二校区", school: schools(:school_1))

    post admin_teachers_path, params: { teacher: {
      name: "越权老师", phone: "123", subject_id: subjects(:math).id, campuse_id: other.id
    } }

    assert_equal campuses(:campuse_1).id, Teacher.find_by!(name: "越权老师").campuse_id
  end

  test "create with a blank name fails without raising" do
    assert_no_difference -> { Teacher.count } do
      post admin_teachers_path, params: { teacher: { name: "", subject_id: subjects(:math).id } }
    end
    assert_redirected_to admin_teachers_path
    assert_match "失败", flash[:alert]
  end

  test "update" do
    teacher = teachers(:math_teacher_1)
    put admin_teacher_path(teacher), params: { teacher: { name: "改名" } }
    assert_redirected_to admin_teachers_path
    assert_equal "改名", teacher.reload.name
  end

  test "update with a blank name fails without raising" do
    teacher = teachers(:math_teacher_1)
    put admin_teacher_path(teacher), params: { teacher: { name: "" } }
    assert_redirected_to admin_teachers_path
    assert_match "失败", flash[:alert]
    assert_equal "张", teacher.reload.name
  end

  test "update cannot modify a teacher from another campus" do
    other = Campuse.create!(name: "第二校区", school: schools(:school_1))
    other_subject = other.subjects.create!(name: "数学", code: "MATH")
    outsider = Teacher.create!(name: "别区老师", subject: other_subject, campuse: other)

    put admin_teacher_path(outsider), params: { teacher: { name: "被篡改" } }

    assert_response :not_found
    assert_equal "别区老师", outsider.reload.name
  end

  test "teacher routes are limited to index, create and update" do
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/admin/teachers/new", method: :get)
    end
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/admin/teachers/1", method: :delete)
    end
  end
end
