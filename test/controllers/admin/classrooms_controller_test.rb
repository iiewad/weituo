require "test_helper"

class Admin::ClassroomsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists classrooms of the current campus" do
    get admin_classrooms_path

    assert_response :success
    assert_select "h1", text: "教室管理"
    assert_select "td", text: classrooms(:one).name
  end

  test "create adds a classroom to the current campus" do
    assert_difference -> { Classroom.count }, 1 do
      post admin_classrooms_path, params: { classroom: { name: "新教室", capacity: 40, remark: "二楼" } }
    end

    assert_redirected_to admin_classrooms_path
    classroom = Classroom.find_by!(name: "新教室", campuse: campuses(:campuse_1))
    assert_equal 40, classroom.capacity
    assert_equal "二楼", classroom.remark
    assert_match "教室已添加", flash[:notice]
  end

  test "create rejects a duplicate name in the same campus" do
    assert_no_difference -> { Classroom.count } do
      post admin_classrooms_path, params: { classroom: { name: classrooms(:one).name } }
    end

    assert_redirected_to admin_classrooms_path
    assert_match "在当前校区已存在", flash[:alert]
  end

  test "import creates classrooms from pasted text" do
    assert_difference -> { Classroom.count }, 2 do
      post import_admin_classrooms_path, params: { classrooms_text: "C301\nC302,25" }
    end

    assert_redirected_to admin_classrooms_path
    assert_match "新增 2 个教室", flash[:notice]
    assert_nil Classroom.find_by!(campuse: campuses(:campuse_1), name: "C301").capacity
    assert_equal 25, Classroom.find_by!(campuse: campuses(:campuse_1), name: "C302").capacity
  end

  test "import skips invalid or existing lines" do
    post import_admin_classrooms_path, params: { classrooms_text: "A101\nC301,abc" }

    assert_redirected_to admin_classrooms_path
    assert_match "没有新增教室", flash[:alert]
  end

  test "import requires pasted text" do
    post import_admin_classrooms_path, params: { classrooms_text: "  " }

    assert_redirected_to admin_classrooms_path
    assert_match "请粘贴", flash[:alert]
  end

  test "update changes the classroom" do
    classroom = classrooms(:one)

    put admin_classroom_path(classroom), params: { classroom: { name: "改名教室", capacity: 25 } }

    assert_redirected_to admin_classrooms_path
    assert_equal "改名教室", classroom.reload.name
    assert_equal 25, classroom.capacity
    assert_match "教室已更新", flash[:notice]
  end

  test "destroy removes the classroom" do
    classroom = classrooms(:two)

    assert_difference -> { Classroom.count }, -1 do
      delete admin_classroom_path(classroom)
    end

    assert_redirected_to admin_classrooms_path
    assert_match "教室已删除", flash[:notice]
  end

  test "destroy is blocked while the classroom is used" do
    classroom = classrooms(:one)
    semester_klasses(:sk_math_3).update!(classroom: classroom)

    assert_no_difference -> { Classroom.count } do
      delete admin_classroom_path(classroom)
    end

    assert_redirected_to admin_classrooms_path
    assert_match "该教室已被班级或课次使用", flash[:alert]
    assert Classroom.exists?(classroom.id)
  end

  test "classrooms of another campus are not reachable" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = Classroom.create!(campuse: other_campuse, name: "外区教室")

    put admin_classroom_path(foreign), params: { classroom: { name: "篡改" } }
    assert_response :not_found

    delete admin_classroom_path(foreign)
    assert_response :not_found
  end

  test "managers can manage classrooms" do
    sign_in_as users(:two)

    get admin_classrooms_path

    assert_response :success
  end

  test "grade directors cannot manage classrooms" do
    sign_in_as create_grade_director

    get admin_classrooms_path

    assert_redirected_to root_path
    assert_match "无权限执行此操作", flash[:alert]
  end

  private
    def create_grade_director
      user = User.create!(name: "教室主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
