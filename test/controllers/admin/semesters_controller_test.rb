require "test_helper"

class Admin::SemestersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists semesters of the current campuse" do
    get admin_semesters_path

    assert_response :success
    assert_select "td", text: semesters(:semester_current).name
    assert_select "td", text: semesters(:semester_next).name
    assert_select ".badge", text: "当前学期"
  end

  test "index offers a grade subject link for each semester" do
    get admin_semesters_path

    [ semesters(:semester_current), semesters(:semester_next) ].each do |semester|
      assert_select "a[href='#{admin_grade_subjects_path(semester_id: semester.id)}']", text: "年级科目"
    end
  end

  test "index does not list semesters from another campuse" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_campuse.semesters.create!(name: "其他校区学期", seq: 1)

    get admin_semesters_path

    assert_response :success
    assert_select "td", text: "其他校区学期", count: 0
  end

  test "index mine filter keeps only semesters holding my classes" do
    semester_klasses(:sk_math_2).update!(grade_director: users(:one))

    get admin_semesters_path(mine: "1")

    assert_response :success
    assert_select "input[type='checkbox'][name='mine'][checked]"
    assert_select "td", text: semesters(:semester_current).name
    assert_select "td", text: semesters(:semester_previous).name, count: 0
    assert_select "td", text: semesters(:semester_next).name, count: 0
    assert_select "span.badge", text: "1 个"
  end

  test "index mine filter defaults to off for admins and managers" do
    get admin_semesters_path

    assert_response :success
    assert_select "input[type='checkbox'][name='mine'][checked]", count: 0
    assert_select "td", text: semesters(:semester_next).name
  end

  test "update keeps the mine filter when redirecting back" do
    put admin_semester_path(semesters(:semester_next)),
      params: { semester: { name: "改名学期" }, mine: "1" }

    assert_redirected_to admin_semesters_path(mine: "1")
  end

  test "create adds a semester to the current campuse" do
    assert_difference -> { Semester.count }, 1 do
      post admin_semesters_path, params: { semester: { name: "新学期", seq: 4 } }
    end

    assert_redirected_to admin_semesters_path
    assert_match "学期已添加", flash[:notice]
    semester = Semester.find_by(name: "新学期")
    assert_equal campuses(:campuse_1), semester.campuse
    assert_not semester.current
  end

  test "create rejects a duplicate seq in the same campuse" do
    assert_no_difference -> { Semester.count } do
      post admin_semesters_path, params: { semester: { name: "重复序号", seq: semesters(:semester_next).seq } }
    end

    assert_redirected_to admin_semesters_path
    assert_match "学期添加失败", flash[:alert]
  end

  test "update renames a semester" do
    put admin_semester_path(semesters(:semester_next)), params: { semester: { name: "改名学期" } }

    assert_redirected_to admin_semesters_path
    assert_match "学期已更新", flash[:notice]
    assert_equal "改名学期", semesters(:semester_next).reload.name
  end

  test "update can flag the current semester and unsets the previous flag" do
    put admin_semester_path(semesters(:semester_next)), params: { semester: { current: "1" } }

    assert_redirected_to admin_semesters_path
    assert semesters(:semester_next).reload.current
    assert_not semesters(:semester_current).reload.current
  end

  test "destroy cascades the semester with its classes" do
    semester = semesters(:semester_next)
    klass_count = semester.semester_klasses.count

    assert_difference -> { Semester.count }, -1 do
      assert_difference -> { SemesterKlass.count }, -klass_count do
        delete admin_semester_path(semester)
      end
    end

    assert_redirected_to admin_semesters_path
    assert_match "已删除", flash[:notice]
  end

  test "destroying the current semester falls back to the smallest seq" do
    delete admin_semester_path(semesters(:semester_current))

    assert_redirected_to admin_semesters_path
    assert_equal semesters(:semester_previous), campuses(:campuse_1).reload.current_semester
  end

  test "cannot manage a semester from another campuse" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)

    put admin_semester_path(other_semester), params: { semester: { name: "篡改" } }
    assert_response :not_found

    delete admin_semester_path(other_semester)
    assert_response :not_found
    assert Semester.exists?(other_semester.id)
  end

  test "managers can manage semesters" do
    sign_in_as users(:two)

    get admin_semesters_path

    assert_response :success
  end

  test "setting the current semester changes the default semester of class list" do
    put admin_semester_path(semesters(:semester_next)), params: { semester: { current: "1" } }

    get admin_semester_klasses_path

    assert_response :success
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_next).name)} ·/
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_current).name)} ·/, count: 0
  end
end
