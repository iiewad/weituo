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

  test "destroying a semester with communication notes cascades the notes" do
    semester = semesters(:semester_next)
    note = CommunicationNote.create!(
      student: students(:student_7_1), campuse: campuses(:campuse_1), semester: semester,
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "待删除", parent_feedback: "", school_plan: "", score: 3
    )

    assert_difference -> { CommunicationNote.count }, -1 do
      delete admin_semester_path(semester)
    end

    assert_redirected_to admin_semesters_path
    assert_match "已删除", flash[:notice]
    assert_not CommunicationNote.exists?(note.id)
  end

  test "destroying the current semester is rejected" do
    assert_no_difference -> { Semester.count } do
      delete admin_semester_path(semesters(:semester_current))
    end

    assert_redirected_to admin_semesters_path
    assert_match "当前学期不能直接删除", flash[:alert]
    assert semesters(:semester_current).reload.current
  end

  test "current semester row has no delete button" do
    get admin_semesters_path

    assert_response :success
    assert_select "tbody tr:nth-child(2) input[name='_method'][value='delete']", count: 0
    assert_select "tbody tr:nth-child(3) input[name='_method'][value='delete']", count: 1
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
