require "test_helper"

class Admin::StudentMergesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
    @grade = grades(:grade_7)
    @target = Student.create!(name: "合并界面测试", campuse: @campuse, grade: @grade, phone: "111")
    @source = Student.create!(
      name: "合并界面测试", campuse: @campuse, grade: @grade, phone: "222",
      birthday: Date.new(2010, 1, 1)
    )
  end

  test "new lists candidates and preserves list params" do
    get new_admin_student_merge_path(
      target_student_id: @target.id, filter: "in_class", from: "duplicates", q: { name_cont: "界面" }
    )

    assert_response :success
    assert_select "input[name='source_student_id'][value='#{@source.id}']"
    assert_select "input[name='target_student_id'][value='#{@target.id}']"
    assert_select "input[name='filter'][value='in_class']"
    assert_select "input[name='from'][value='duplicates']"
    assert_select "input[name='q[name_cont]'][value='界面']"
    assert_select "a[href=?]", admin_duplicate_students_path(filter: "in_class", q: { name_cont: "界面" }), text: "重名检查"
  end

  test "new shows empty state when there are no candidates" do
    student = Student.create!(name: "无候选测试", campuse: @campuse, grade: @grade)

    get new_admin_student_merge_path(target_student_id: student.id)

    assert_response :success
    assert_includes response.body, "没有找到其他同校区同年级同名的在册学员"
  end

  test "preview shows planned changes and confirmation form" do
    get preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: @source.id)

    assert_response :success
    assert_includes response.body, "生日"
    assert_not_includes response.body, "存在冲突，不能合并"
    assert_select "input[name='confirmed'][type='checkbox']"
    assert_select "input[name='target_student_id'][value='#{@target.id}']"
    assert_select "input[name='source_student_id'][value='#{@source.id}']"
  end

  test "preview lists conflicts and hides confirmation form" do
    ExamRecord.create!(exam: exams(:exam_current), student: @target)
    ExamRecord.create!(exam: exams(:exam_current), student: @source)

    get preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: @source.id)

    assert_response :success
    assert_includes response.body, "存在冲突，不能合并"
    assert_includes response.body, "期中考试"
    assert_select "input[name='confirmed']", count: 0
  end

  test "create requires confirmation before merging" do
    assert_no_difference -> { StudentMerge.count } do
      post admin_student_merges_path, params: { target_student_id: @target.id, source_student_id: @source.id }
    end

    assert_redirected_to preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: @source.id)
    assert_match "请先勾选确认", flash[:alert]
    assert_nil @source.reload.deleted_at
  end

  test "create merges confirmed pair and returns to students list" do
    assert_difference -> { StudentMerge.count }, 1 do
      post admin_student_merges_path, params: {
        target_student_id: @target.id, source_student_id: @source.id, confirmed: "1",
        filter: "in_class", q: { name_cont: "界面" }
      }
    end

    assert_redirected_to admin_students_path(filter: "in_class", q: { name_cont: "界面" })
    assert_match "已将", flash[:notice]
    assert @source.reload.deleted?
    assert @source.merged?
    assert_equal @target.id, StudentMerge.last.target_student_id
    assert_equal users(:one).id, StudentMerge.last.actor_id
    assert_equal Date.new(2010, 1, 1), @target.reload.birthday
  end

  test "create returns to follow up list when opened from follow up" do
    post admin_student_merges_path, params: {
      target_student_id: @target.id, source_student_id: @source.id, confirmed: "1",
      from: "follow_up", contact_status: "uncontacted"
    }

    assert_redirected_to admin_student_follow_ups_path(contact_status: "uncontacted")
    assert @source.reload.deleted?
  end

  test "create returns to duplicate list when opened from duplicate check" do
    post admin_student_merges_path, params: {
      target_student_id: @target.id, source_student_id: @source.id, confirmed: "1",
      from: "duplicates"
    }

    assert_redirected_to admin_duplicate_students_path
    assert @source.reload.deleted?
  end

  test "create rejects ineligible pair" do
    other = Student.create!(name: "不同名", campuse: @campuse, grade: @grade)

    assert_no_difference -> { StudentMerge.count } do
      post admin_student_merges_path, params: {
        target_student_id: @target.id, source_student_id: other.id, confirmed: "1"
      }
    end

    assert_redirected_to new_admin_student_merge_path(target_student_id: @target.id)
    assert_match "只能合并同校区同年级同名", flash[:alert]
    assert_nil other.reload.deleted_at
  end

  test "create rechecks conflicts at submit time" do
    get preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: @source.id)
    assert_response :success

    ExamRecord.create!(exam: exams(:exam_current), student: @target)
    ExamRecord.create!(exam: exams(:exam_current), student: @source)

    assert_no_difference -> { StudentMerge.count } do
      post admin_student_merges_path, params: {
        target_student_id: @target.id, source_student_id: @source.id, confirmed: "1"
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "合并未执行"
    assert_includes response.body, "存在冲突，不能合并"
    assert_nil @source.reload.deleted_at
  end

  test "manager and grade director can merge within authorized grades" do
    manager = users(:two)
    sign_in_as manager
    get new_admin_student_merge_path(target_student_id: @target.id)
    assert_response :not_found

    grade8_target = Student.create!(name: "经理合并测试", campuse: @campuse, grade: grades(:grade_8))
    grade8_source = Student.create!(name: "经理合并测试", campuse: @campuse, grade: grades(:grade_8))
    get new_admin_student_merge_path(target_student_id: grade8_target.id)
    assert_response :success
    assert_select "input[name='source_student_id'][value='#{grade8_source.id}']"

    director = create_grade_director
    sign_in_as director
    get preview_admin_student_merges_path(target_student_id: grade8_target.id, source_student_id: grade8_source.id)
    assert_response :not_found

    post admin_student_merges_path, params: {
      target_student_id: @target.id, source_student_id: @source.id, confirmed: "1"
    }
    assert_redirected_to admin_students_path
    assert_equal director.id, StudentMerge.last.actor_id
    assert @source.reload.deleted?
  end

  test "user without manage students capability is rejected" do
    user = User.create!(name: "无权限合并#{User.count}", password: "password")
    UserCampuse.new(
      user:, school: @campuse.school, campuse: @campuse, role: "", grade_ids: [ @grade.id ]
    ).save!(validate: false)
    sign_in_as user

    get new_admin_student_merge_path(target_student_id: @target.id)

    assert_redirected_to root_path
    assert_match "无权限合并学员", flash[:alert]
  end

  test "deleted or cross campus students cannot be loaded for merge" do
    @source.soft_delete!
    get preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: @source.id)
    assert_response :not_found

    other_campuse = Campuse.create!(name: "合并第二校区", school: @campuse.school)
    cross_campus = Student.create!(name: "合并界面测试", campuse: other_campuse, grade: @grade)
    get preview_admin_student_merges_path(target_student_id: @target.id, source_student_id: cross_campus.id)
    assert_response :not_found
  end

  private
    def create_grade_director
      user = User.create!(name: "合并主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, school: schools(:school_1), campuse: @campuse, role: "grade_director", grade_ids: [ @grade.id ], genre_ids: [ "TG" ]
      )
      user
    end
end
