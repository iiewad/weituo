require "test_helper"

class StudentExclusionTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @user = users(:one)
    @student = students(:student_7_3)
    @semester = semesters(:semester_current)
  end

  test "pending record is valid and approved requires review fields" do
    record = build_exclusion
    assert record.valid?

    approved = build_exclusion(status: "approved")
    assert_not approved.valid?
    assert_includes approved.errors[:reviewed_by], "不能为空"
    assert_includes approved.errors[:reviewed_at], "不能为空"
  end

  test "reason requires non-blank rich text" do
    blank = build_exclusion(reason: "")
    assert_not blank.valid?
    assert_includes blank.errors[:reason], "不能为空"

    empty_html = build_exclusion(reason: "<div><br></div>")
    assert_not empty_html.valid?
    assert_includes empty_html.errors[:reason], "不能为空"
  end

  test "approve reject and revoke follow the state machine" do
    record = build_exclusion
    record.save!
    assert record.approve!(reviewer: @user, note: "同意")
    assert record.reload.approved?
    assert_equal @user, record.reviewed_by
    assert_equal "同意", record.review_note

    assert record.revoke!(actor: @user, note: "恢复")
    assert record.reload.revoked?
    assert_not record.revoke!(actor: @user)

    rejected = build_exclusion(student: students(:student_7_4))
    rejected.save!
    assert_not rejected.reject!(reviewer: @user, note: "")
    assert_includes rejected.errors[:review_note], "请填写驳回原因"
    assert rejected.reject!(reviewer: @user, note: "不符合")
    assert rejected.reload.rejected?
  end

  test "approved_student_ids only includes approved records of the campus and semester" do
    current_student = students(:student_7_5)
    previous_student = students(:student_7_6)
    build_exclusion(
      student: current_student, status: "approved",
      reviewed_by: @user, reviewed_at: Time.current
    ).save!
    build_exclusion(
      student: previous_student, semester: semesters(:semester_previous), status: "approved",
      reviewed_by: @user, reviewed_at: Time.current
    ).save!
    build_exclusion(student: students(:student_7_7)).save!

    current_ids = StudentExclusion.approved_student_ids(@campuse.id, @semester.id)
    assert_includes current_ids, current_student.id
    assert_not_includes current_ids, previous_student.id
    assert_not_includes current_ids, students(:student_7_7).id

    by_semester = StudentExclusion.approved_student_ids_by_semester(@campuse.id)
    assert_includes by_semester[@semester.id], current_student.id
    assert_includes by_semester[semesters(:semester_previous).id], previous_student.id

    other_campuse = Campuse.create!(school: schools(:school_1), name: "排除测试校区")
    other_semester = other_campuse.semesters.create!(name: "外部学期", seq: 1, current: true)
    other_student = Student.create!(campuse: other_campuse, name: "外部学员")
    StudentExclusion.create!(
      campuse: other_campuse, semester: other_semester, student: other_student, status: "approved",
      reason: "外部", requested_by: @user, reviewed_by: @user, reviewed_at: Time.current
    )

    assert_not_includes StudentExclusion.approved_student_ids(@campuse.id, @semester.id), other_student.id
  end

  test "only one active record per student per semester" do
    build_exclusion(student: students(:student_7_7)).save!
    duplicate = build_exclusion(student: students(:student_7_7))

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:student_id], "该学员本学期已有待审批或已通过的排除记录"

    other_semester = build_exclusion(
      student: students(:student_7_7), semester: semesters(:semester_previous)
    )
    assert other_semester.valid?
  end

  test "student must belong to the campus and be active on create" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "归属测试校区")
    other_semester = other_campuse.semesters.create!(name: "归属学期", seq: 1, current: true)
    record = build_exclusion(campuse: other_campuse, semester: other_semester)
    assert_not record.valid?
    assert_includes record.errors[:student], "不属于当前校区"

    deleted = students(:student_7_8)
    deleted.update!(deleted_at: Time.current)
    assert_not build_exclusion(student: deleted).valid?
  end

  test "semester must belong to the campus" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "学期测试校区")
    other_semester = other_campuse.semesters.create!(name: "学期测试", seq: 1, current: true)

    record = build_exclusion(semester: other_semester)

    assert_not record.valid?
    assert_includes record.errors[:semester], "不属于当前校区"
  end

  private
    def build_exclusion(attributes = {})
      StudentExclusion.new({
        campuse: @campuse,
        semester: @semester,
        student: @student,
        reason: "特殊学员",
        requested_by: @user
      }.merge(attributes))
    end
end
