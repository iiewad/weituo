require "test_helper"

# 阶段4：超管临时解锁后的「更正」白名单——放行考勤/成绩/名单/补课/班级排课/排除审批/沟通记录，
# 仍禁删除学期班级、硬删、改结构与考试指针；解锁期写操作逐条留痕 corrected_write。
class Admin::SemesterCorrectionTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @historical = semesters(:semester_previous)
  end

  def unlock(reason = "更正")
    @historical.unlock_for_correction!(users(:one), reason)
  end

  test "unlocked historical allows attendance mark and audits the write" do
    unlock
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id)

    assert_difference -> { SemesterAuditLog.where(event: "corrected_write").count }, 1 do
      put mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")
    end
    assert_equal "absent", attendance.reload.status
    audit = SemesterAuditLog.recent.first
    assert_equal "考勤状态修改", audit.details["action"]
    assert_equal @historical, audit.to_semester
    assert_equal "更正", audit.reason
  end

  test "unlocked historical allows started-class roster removal and restore" do
    unlock
    sk = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)

    delete admin_semester_klass_klass_student_path(sk, ks)
    assert_match "已移出班级", flash[:notice]
    assert ks.reload.archived_at.present?
    assert_equal "名单移出", SemesterAuditLog.recent.first.details["action"]

    put restore_admin_semester_klass_klass_student_path(sk, ks)
    assert_nil ks.reload.archived_at
    assert_equal "名单恢复", SemesterAuditLog.recent.first.details["action"]
  end

  test "unlocked historical allows communication update and destroy" do
    unlock
    note = CommunicationNote.create!(
      student: students(:student_7_1), campuse: campuses(:campuse_1), semester: @historical,
      author: users(:one), happened_at: 2.years.ago, channel: "phone",
      student_issue: "历史回访", parent_feedback: "原反馈", school_plan: "原方案", score: 3
    )

    patch admin_communication_path(note), params: { communication_note: { student_issue: "改写历史" } }
    assert_equal "改写历史", note.reload.student_issue
    assert_equal "沟通记录更新", SemesterAuditLog.recent.first.details["action"]

    assert_difference "CommunicationNote.count", -1 do
      delete admin_communication_path(note)
    end
    assert_equal "沟通记录删除", SemesterAuditLog.recent.first.details["action"]
  end

  test "unlocked historical allows exclusion approve and revoke" do
    unlock
    exclusion = StudentExclusion.create!(
      campuse: campuses(:campuse_1), semester: @historical,
      student: students(:student_7_1), requested_by: users(:one), status: "pending",
      reason: "历史更正排除"
    )

    patch approve_admin_student_exclusion_path(exclusion), params: { review_note: "同意" }
    assert_equal "approved", exclusion.reload.status
    assert_equal "排除通过", SemesterAuditLog.recent.first.details["action"]

    patch revoke_admin_student_exclusion_path(exclusion), params: { revoke_note: "恢复" }
    assert_equal "revoked", exclusion.reload.status
  end

  test "unlocked historical allows score correction for a historical exam" do
    unlock
    exam = exams(:exam_previous)
    student = klass_students(:ks_1).student
    ExamFullScore.create!(
      exam: exam, grade: grades(:grade_7), subject: subjects(:math), full_score: 100
    )

    get edit_admin_exam_score_path(exam, student)
    assert_response :success

    assert_difference -> { SemesterAuditLog.where(event: "corrected_write").count }, 1 do
      patch admin_exam_score_path(exam, student), params: {
        scores: { "1" => { score: "88", full_score: "100" } }
      }
    end
    assert_equal "成绩后台修正", SemesterAuditLog.recent.first.details["action"]
    record = ExamRecord.find_by!(exam: exam, student: student)
    assert_equal BigDecimal("88"), record.exam_scores.find_by(subject_id: 1).score
  end

  test "unlocked historical edit drawer opens and scheduling field writes pass" do
    unlock
    sk = semester_klasses(:sk_math_1)

    get drawer_admin_semester_klasses_path(kind: "edit", id: sk.id)
    assert_response :success

    patch update_field_admin_semester_klass_path(sk),
      params: { field: "teacher_id", semester_klass: { teacher_id: teachers(:math_teacher_2).id } }
    assert_equal teachers(:math_teacher_2).id, sk.reload.teacher_id
    audit = SemesterAuditLog.recent.first
    assert_equal "班级排课字段更正", audit.details["action"]
    assert_equal "teacher_id", audit.details["field"]
  end

  test "unlocked historical still refuses structural klass changes" do
    unlock
    sk = semester_klasses(:sk_math_1)

    put admin_semester_klass_path(sk), params: { semester_klass: { genre: "XQ" } }
    assert_match "临时解锁期间班级仅支持排课字段更正", flash[:alert]
    assert_equal "TG", sk.reload.genre
    assert_no_difference -> { SemesterAuditLog.where(event: "corrected_write").count } do
      put admin_semester_klass_path(sk), params: { semester_klass: { genre: "XQ" } }
    end

    patch update_field_admin_semester_klass_path(sk), params: { field: "genre", semester_klass: { genre: "XQ" } }
    assert_match "临时解锁期间班级仅支持排课字段更正", response.body
    assert_equal "TG", sk.reload.genre
  end

  test "unlocked historical still refuses deletes and hard deletes" do
    unlock
    sk = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)

    assert_no_difference -> { SemesterKlass.unscoped.count } do
      delete admin_semester_klass_path(sk)
    end
    assert_equal "临时解锁仅用于更正，不支持删除学期、班级或学员。", flash[:alert]

    assert_no_difference -> { KlassStudent.unscoped.count } do
      delete purge_batch_admin_semester_klass_klass_students_path(sk), params: { ids: [ ks.id ] }
    end
    assert_equal "临时解锁仅用于更正，不支持删除学期、班级或学员。", flash[:alert]

    assert_no_difference -> { Semester.count } do
      delete admin_semester_path(@historical)
    end
    assert_match "不能删除", flash[:alert]
  end

  test "unlocked historical still refuses semester structural edits" do
    unlock
    old_name = @historical.name
    put admin_semester_path(@historical), params: { semester: { name: "改名" } }
    assert_match "临时解锁仅用于更正，不支持修改学期名称、序号或类型", flash[:alert]
    assert_equal old_name, @historical.reload.name
  end

  test "writes are refused again once the unlock expires" do
    unlock
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id)
    @historical.update_columns(unlocked_at: (Semester::UNLOCK_TTL + 1.minute).ago)

    put mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")
    assert_match "已锁定只读", flash[:alert]
    assert_not_equal "absent", attendance.reload.status
    # 到期落定的自动重锁已记账，但没有更正写
    audit = SemesterAuditLog.recent.first
    assert_equal "relock", audit.event
    assert_equal true, audit.details["auto"]
    assert audit.details["expires_at"].present?
    assert audit.details["settled_at"].present?
  end
end
