require "test_helper"

class Admin::StudentExclusionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @campuse = campuses(:campuse_1)
    @admin = users(:one)
    @manager = users(:two)
  end

  test "admin creates an approved exclusion immediately" do
    sign_in_as @admin
    student = students(:student_7_3)

    assert_difference "StudentExclusion.count", 1 do
      post admin_student_exclusions_path, params: { student_id: student.id, reason: "特殊学员" }
    end

    exclusion = StudentExclusion.last
    assert exclusion.approved?
    assert_equal semesters(:semester_current), exclusion.semester
    assert_equal @admin, exclusion.reviewed_by
    assert_equal "超级管理员发起，直接生效", exclusion.review_note
    assert_redirected_to admin_student_exclusions_path(status: "approved")
  end

  test "grade director can request for a managed student only" do
    director = create_director
    managed = students(:student_7_3)
    # 在班 + 年级/班型匹配即由 GradeDirectorAssignment 动态归到该主任
    managed.join_klass(semester_klasses(:sk_math_2))
    sign_in_as director

    assert_difference "StudentExclusion.count", 1 do
      post admin_student_exclusions_path, params: { student_id: managed.id, reason: "特殊情况" }
    end
    exclusion = StudentExclusion.last
    assert exclusion.pending?
    assert_equal semesters(:semester_current), exclusion.semester
    assert_equal director, exclusion.requested_by
    assert_redirected_to admin_student_exclusions_path(status: "pending")

    unmanaged = students(:student_7_2)
    assert_no_difference "StudentExclusion.count" do
      post admin_student_exclusions_path, params: { student_id: unmanaged.id, reason: "越权" }
    end
    assert_match "只能对自己管理的学员发起排除申请", flash[:alert]
  end

  test "manager creates an approved exclusion immediately" do
    sign_in_as @manager
    student = students(:student_8_1)

    assert_difference "StudentExclusion.count", 1 do
      post admin_student_exclusions_path, params: { student_id: student.id, reason: "管理员排除" }
    end

    exclusion = StudentExclusion.last
    assert exclusion.approved?
    assert_equal @manager, exclusion.reviewed_by
    assert_equal "管理员发起，直接生效", exclusion.review_note
    assert_equal semesters(:semester_current), exclusion.semester
    assert_redirected_to admin_student_exclusions_path(status: "approved")
  end

  test "manager approves rejects and revokes within allowed grades" do
    sign_in_as @manager

    pending = create_exclusion(student: students(:student_8_1), status: "pending")
    patch approve_admin_student_exclusion_path(pending), params: { review_note: "同意" }
    assert pending.reload.approved?
    assert_equal @manager, pending.reviewed_by
    assert_equal "同意", pending.review_note

    approved = create_exclusion(student: students(:student_8_2), status: "approved")
    patch revoke_admin_student_exclusion_path(approved), params: { revoke_note: "恢复" }
    assert approved.reload.revoked?
    assert_equal @manager, approved.revoked_by

    rejected = create_exclusion(student: students(:student_8_3), status: "pending")
    patch reject_admin_student_exclusion_path(rejected), params: { review_note: "" }
    assert rejected.reload.pending?
    assert_match "请填写驳回原因", flash[:alert]

    patch reject_admin_student_exclusion_path(rejected), params: { review_note: "不符合" }
    assert rejected.reload.rejected?
  end

  test "grade director cannot approve" do
    director = create_director
    sign_in_as director
    pending = create_exclusion(student: students(:student_7_3), status: "pending")

    patch approve_admin_student_exclusion_path(pending)
    assert_redirected_to root_path
    assert_match "无权限审批排除申请", flash[:alert]
    assert pending.reload.pending?
  end

  test "request form preselects and opens the drawer for a student query" do
    sign_in_as @admin
    student = students(:student_7_3)

    get admin_student_exclusions_path(student_id: student.id)

    assert_response :success
    assert_select "input#drawer-exclusion-new[checked]"
    assert_select "select[name='student_id'] option[selected][value='#{student.id}']"
  end

  test "request form renders the trix rich text editor" do
    sign_in_as @admin

    get admin_student_exclusions_path

    assert_response :success
    assert_select "trix-editor", minimum: 1
    assert_select "trix-editor.exclusion-reason-editor", minimum: 1
    assert_select "trix-editor[data-direct-upload-url]", minimum: 1
    assert_select "input[type='hidden'][name='reason']", minimum: 1
  end

  test "detail drawer renders the rich text reason as html" do
    exclusion = create_exclusion(
      student: students(:student_8_1), status: "approved",
      reason: "<div><strong>重点</strong> 需要长期请假</div>"
    )

    sign_in_as @manager
    get admin_student_exclusions_path(status: "all")

    assert_response :success
    assert_select "div.trix-content strong", text: "重点"
    assert_select "#exclusion-row-#{exclusion.id} p", text: /重点 需要长期请假/
  end

  test "all status tab shows records of every status" do
    pending = create_exclusion(student: students(:student_8_1), status: "pending")
    approved = create_exclusion(student: students(:student_8_2), status: "approved")

    sign_in_as @manager
    get admin_student_exclusions_path(status: "all")

    assert_response :success
    assert_select "#exclusion-row-#{pending.id}"
    assert_select "#exclusion-row-#{approved.id}"
  end

  test "index filters by semester" do
    current = create_exclusion(student: students(:student_8_1), status: "pending")
    previous = create_exclusion(
      student: students(:student_8_2), status: "pending", semester: semesters(:semester_previous)
    )

    sign_in_as @manager
    get admin_student_exclusions_path(status: "all", semester_id: semesters(:semester_current).id)

    assert_response :success
    assert_select "#exclusion-row-#{current.id}"
    assert_select "#exclusion-row-#{previous.id}", count: 0
  end

  test "index scopes records to the manager's allowed grades" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "排除控制器测试校区")
    other_grade = other_campuse.grades.create!(level: 7, name: "7年级")
    other_semester = other_campuse.semesters.create!(name: "外部学期", seq: 1, current: true)
    other_student = Student.create!(campuse: other_campuse, grade: other_grade, name: "外部学员")
    outside = StudentExclusion.create!(
      campuse: other_campuse, semester: other_semester, student: other_student, status: "pending",
      reason: "外部", requested_by: @admin
    )
    visible = create_exclusion(student: students(:student_8_1), status: "pending")
    hidden = create_exclusion(student: students(:student_7_3), status: "pending")

    sign_in_as @manager
    get admin_student_exclusions_path(status: "pending")

    assert_response :success
    assert_select "#exclusion-row-#{visible.id}"
    assert_select "#exclusion-row-#{hidden.id}", count: 0
    assert_select "#exclusion-row-#{outside.id}", count: 0
  end

  private
    def create_director
      user = User.create!(name: "排除主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: @campuse, role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end

    def create_exclusion(student:, status:, reason: "特殊学员", semester: semesters(:semester_current))
      attributes = { campuse: @campuse, semester:, student:, reason:, requested_by: @admin, status: }
      if status == "approved"
        attributes.merge!(reviewed_by: @admin, reviewed_at: Time.current)
      end
      StudentExclusion.create!(attributes)
    end
end
