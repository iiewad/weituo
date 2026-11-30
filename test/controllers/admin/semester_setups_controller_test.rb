require "test_helper"

class Admin::SemesterSetupsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "step one is reachable before any semester exists and defaults to current" do
    campuses(:campuse_1).semesters.destroy_all

    get admin_semester_setup_path

    assert_response :success
    assert_select "h1", text: "学期准备"
    assert_select "input[name='semester[current]'][checked]"
  end

  test "creating a semester advances to step two with the new semester id" do
    assert_difference -> { Semester.count }, 1 do
      post admin_semester_setup_create_semester_path, params: { semester: { name: "准备学期", seq: 9, current: "0" } }
    end

    semester = Semester.find_by!(name: "准备学期")
    assert_redirected_to admin_semester_setup_path(step: "grade_subjects", semester_id: semester.id)
    assert_match "学期已添加", flash[:notice]
    assert_not semester.current?
  end

  test "step two renders the matrix and dictionary forms for the target semester" do
    semester = campuses(:campuse_1).semesters.create!(name: "准备学期", seq: 9)

    get admin_semester_setup_path(step: "grade_subjects", semester_id: semester.id)

    assert_response :success
    assert_select "h1", text: "学期准备"
    assert_select "input[type='checkbox'][name='combinations[]']", minimum: 1
    assert_select "input[name='grade[level]']"
    assert_select "input[name='subject[code]']"
  end

  test "step two writes combinations into the target semester even when it is not current" do
    semester = campuses(:campuse_1).semesters.create!(name: "准备学期", seq: 9)

    put admin_semester_setup_sync_path(step: "grade_subjects", semester_id: semester.id), params: { combinations: [ "7-2" ] }

    assert_redirected_to admin_semester_setup_path(step: "times", semester_id: semester.id)
    added = campuses(:campuse_1).grade_subjects.find_by!(semester: semester, grade_id: 7, subject_id: 2)
    assert_equal 16, added.times
    assert_equal 1, campuses(:campuse_1).grade_subjects.where(semester_id: semester.id).count
    assert_equal 2, campuses(:campuse_1).grade_subjects.where(semester_id: semesters(:semester_current).id).count
  end

  test "step three updates times without dropping the target semester combinations" do
    semester = campuses(:campuse_1).semesters.create!(name: "准备学期", seq: 9)
    combo = campuses(:campuse_1).grade_subjects.create!(
      semester: semester, grade: grades(:grade_7), subject: subjects(:math), times: 16
    )

    put admin_semester_setup_sync_path(step: "times", semester_id: semester.id), params: {
      combinations: [ "7-1" ], times: { "7-1" => "20" }
    }

    assert_redirected_to admin_semester_setup_path(step: "times", semester_id: semester.id, done: 1)
    assert_equal 20, combo.reload.times
    assert_equal 1, campuses(:campuse_1).grade_subjects.where(semester_id: semester.id).count
  end

  test "a semester from another campus is rejected" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)

    get admin_semester_setup_path(step: "grade_subjects", semester_id: other_semester.id)
    assert_redirected_to admin_semester_setup_path
    assert_match "请先创建学期", flash[:alert]

    put admin_semester_setup_sync_path(step: "times", semester_id: other_semester.id), params: { combinations: [] }
    assert_redirected_to admin_semester_setup_path
    assert_match "不属于当前校区", flash[:alert]
  end

  test "adding a grade from the wizard returns to the wizard step" do
    setup_url = admin_semester_setup_path(step: "grade_subjects", semester_id: semesters(:semester_current).id)

    assert_difference -> { Grade.count }, 1 do
      post admin_grades_path, params: { grade: { level: 10, name: "测试年级" } },
                              headers: { "HTTP_REFERER" => setup_url }
    end

    assert_redirected_to setup_url
  end

  test "managers cannot open the wizard" do
    sign_in_as users(:two)

    get admin_semester_setup_path

    assert_redirected_to root_path
    assert_match "超级管理员", flash[:alert]
  end
end
