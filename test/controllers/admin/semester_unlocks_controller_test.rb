require "test_helper"

# 阶段4：超管临时解锁更正通道
class Admin::SemesterUnlocksControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "super admin unlocks a historical semester with a reason" do
    semester = semesters(:semester_previous)

    assert_difference -> { SemesterAuditLog.where(event: "unlock").count }, 1 do
      post unlock_admin_semester_path(semester), params: { reason_preset: "成绩", reason: "补录期末缺考" }
    end

    assert_redirected_to admin_semesters_path
    assert_match "已临时解锁", flash[:notice]
    semester.reload
    assert_equal "成绩：补录期末缺考", semester.unlock_reason
    assert_equal users(:one), semester.unlock_actor
    assert semester.correction_unlocked?

    audit = SemesterAuditLog.recent.first
    assert_equal "unlock", audit.event
    assert_equal semester, audit.to_semester
  end

  test "unlock refuses without a reason" do
    semester = semesters(:semester_previous)

    assert_no_difference -> { SemesterAuditLog.count } do
      post unlock_admin_semester_path(semester), params: { reason_preset: "其他", reason: "" }
    end

    assert_match "请填写解锁更正的原因。", flash[:alert]
    assert_nil semester.reload.unlocked_at
  end

  # 表单不再静态 required：快捷项单独成原因即可提交（服务端仍拦全空与「其他」缺说明）
  test "preset alone without detail unlocks with the preset as the reason" do
    semester = semesters(:semester_previous)

    assert_difference -> { SemesterAuditLog.where(event: "unlock").count }, 1 do
      post unlock_admin_semester_path(semester), params: { reason_preset: "考勤", reason: "  " }
    end

    assert_redirected_to admin_semesters_path
    assert_equal "考勤", semester.reload.unlock_reason
    assert_equal "考勤", SemesterAuditLog.recent.first.reason
  end

  test "blank preset and blank detail are refused" do
    semester = semesters(:semester_previous)

    assert_no_difference -> { SemesterAuditLog.count } do
      post unlock_admin_semester_path(semester), params: { reason_preset: "", reason: "" }
    end

    assert_match "请填写解锁更正的原因。", flash[:alert]
  end

  test "unlock refuses non-historical semesters" do
    [ semesters(:semester_current), semesters(:semester_next) ].each do |semester|
      post unlock_admin_semester_path(semester), params: { reason: "误操作" }
      assert_match "仅超级管理员可以临时解锁历史学期。", flash[:alert]
      assert_nil semester.reload.unlocked_at
    end
  end

  test "only one valid unlock per semester" do
    semester = semesters(:semester_previous)
    post unlock_admin_semester_path(semester), params: { reason: "考勤" }

    post unlock_admin_semester_path(semester), params: { reason: "成绩" }
    assert_match "该学期已处于临时解锁状态，请先重新锁定。", flash[:alert]
    assert_equal "考勤", semester.reload.unlock_reason
  end

  test "manager and grade director are refused direct unlock" do
    semester = semesters(:semester_previous)
    sign_in_as users(:two)

    assert_no_difference -> { SemesterAuditLog.count } do
      post unlock_admin_semester_path(semester), params: { reason: "成绩" }
    end
    assert_match "仅超级管理员可以临时解锁历史学期。", flash[:alert]
    assert_nil semester.reload.unlocked_at

    director = create_grade7_director
    sign_in_as director
    post unlock_admin_semester_path(semester), params: { reason: "成绩" }
    assert_match "仅超级管理员可以临时解锁历史学期。", flash[:alert]
    assert_nil semester.reload.unlocked_at
  end

  test "relock clears the unlock and writes a relock audit entry" do
    semester = semesters(:semester_previous)
    post unlock_admin_semester_path(semester), params: { reason: "名单" }

    assert_difference -> { SemesterAuditLog.where(event: "relock").count }, 1 do
      delete relock_admin_semester_path(semester)
    end

    assert_match "已重新锁定", flash[:notice]
    semester.reload
    assert_nil semester.unlocked_at
    assert_nil semester.unlock_reason
    assert_nil semester.unlock_actor_id
  end

  test "relock of an expired unlock settles as automatic" do
    semester = semesters(:semester_previous)
    post unlock_admin_semester_path(semester), params: { reason: "成绩" }
    semester.update_columns(unlocked_at: (Semester::UNLOCK_TTL + 1.minute).ago)

    delete relock_admin_semester_path(semester)

    assert_nil semester.reload.unlocked_at
    audit = SemesterAuditLog.recent.first
    assert_equal "relock", audit.event
    assert_equal true, audit.details["auto"]
  end

  test "semester page shows the unlock entry, banner and relock button for super admin" do
    get admin_semesters_path
    assert_response :success
    assert_select "[data-semester-unlock-banner]", 0
    assert_match "临时解锁更正", response.body

    semester = semesters(:semester_previous)
    post unlock_admin_semester_path(semester), params: { reason: "成绩" }
    get admin_semesters_path

    assert_match "已临时解锁 · 剩余", response.body
    assert_select "[data-semester-unlock-banner=?]", semester.id.to_s
    assert_match "重新锁定", response.body
  end

  test "banner stays campus-wide on other admin pages and hides for managers" do
    semester = semesters(:semester_previous)
    post unlock_admin_semester_path(semester), params: { reason: "成绩" }

    get admin_semester_klasses_path(semester_id: semester.id)
    assert_match "已临时解锁更正", response.body
    assert_match "原因：成绩", response.body

    sign_in_as users(:two)
    get admin_semesters_path
    assert_match "已临时解锁 · 剩余", response.body
    assert_match "已临时解锁更正", response.body
    assert_select "form[action=?]", relock_admin_semester_path(semester), 0
    assert_select "form[action=?]", unlock_admin_semester_path(semester), 0
  end

  private
    def create_grade7_director
      user = User.create!(name: "解锁测试主任", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
