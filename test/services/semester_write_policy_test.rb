require "test_helper"

class SemesterWritePolicyTest < ActiveSupport::TestCase
  test "statuses derive from seq against the effective current semester" do
    assert_equal :historical, SemesterWritePolicy.status_for(semesters(:semester_previous))
    assert_equal :current, SemesterWritePolicy.status_for(semesters(:semester_current))
    assert_equal :preparing, SemesterWritePolicy.status_for(semesters(:semester_next))

    beyond = create_beyond_semester
    assert_equal :future, SemesterWritePolicy.status_for(beyond)
  end

  test "without a current flag the earliest semester is the effective current" do
    semesters(:semester_current).update_columns(current: false)

    # 回退到最小 seq 后，原「当前」变成准备中的下学期，最晚学期只读
    assert_equal :current, SemesterWritePolicy.status_for(semesters(:semester_previous))
    assert_equal :preparing, SemesterWritePolicy.status_for(semesters(:semester_current))
    assert_equal :future, SemesterWritePolicy.status_for(semesters(:semester_next))
  end

  test "the latest semester has no next semester to prepare" do
    # 把当前标记挪到最晚学期：related_next_semester 为空，不存在 preparing 状态
    semesters(:semester_current).update_columns(current: false)
    semesters(:semester_next).update_columns(current: true)

    assert_equal :historical, SemesterWritePolicy.status_for(semesters(:semester_previous))
    assert_equal :historical, SemesterWritePolicy.status_for(semesters(:semester_current))
    assert_equal :current, SemesterWritePolicy.status_for(semesters(:semester_next))
  end

  test "blank semester has no status" do
    assert_nil SemesterWritePolicy.status_for(nil)
    assert_not SemesterWritePolicy.operational?(nil)
    assert_not SemesterWritePolicy.preparable?(nil)
  end

  test "operational only allows the current semester" do
    assert SemesterWritePolicy.allows?(semesters(:semester_current), :operational)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_previous), :operational)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_next), :operational)
    assert_not SemesterWritePolicy.allows?(create_beyond_semester, :operational)
  end

  test "preparation allows current and next only" do
    assert SemesterWritePolicy.allows?(semesters(:semester_current), :preparation)
    assert SemesterWritePolicy.allows?(semesters(:semester_next), :preparation)
    assert SemesterWritePolicy.allows?(semesters(:semester_next), :preparable)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_previous), :preparation)
    assert_not SemesterWritePolicy.allows?(create_beyond_semester, :preparation)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_current), :unknown)
  end

  test "allow! passes writes and raises Denied with context" do
    assert SemesterWritePolicy.allow!(semesters(:semester_current))
    assert SemesterWritePolicy.allow!(semesters(:semester_next), requirement: :preparation)

    error = assert_raises(SemesterWritePolicy::Denied) do
      SemesterWritePolicy.allow!(semesters(:semester_previous), record: semester_klasses(:sk_math_1))
    end
    assert_equal semesters(:semester_previous), error.semester
    assert_equal :operational, error.requirement
    assert_equal semester_klasses(:sk_math_1), error.record
    assert_equal SemesterWritePolicy.message_for(semesters(:semester_previous)), error.message
  end

  test "correction allows current always, historical only while an unlock is valid" do
    assert SemesterWritePolicy.allows?(semesters(:semester_current), :correction)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_previous), :correction)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_next), :correction)
    assert_not SemesterWritePolicy.allows?(create_beyond_semester, :correction)

    semesters(:semester_previous).update_columns(unlocked_at: Time.current, unlock_reason: "成绩", unlock_actor_id: users(:one).id)
    assert SemesterWritePolicy.allows?(semesters(:semester_previous), :correction)

    # 超过 2 小时窗口自动失效（惰性落定）
    semesters(:semester_previous).update_columns(unlocked_at: (Semester::UNLOCK_TTL + 1.minute).ago)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_previous), :correction)
    assert_nil semesters(:semester_previous).reload.unlocked_at
  end

  test "correction never unlocks preparing or future semesters" do
    semesters(:semester_next).update_columns(unlocked_at: Time.current, unlock_actor_id: users(:one).id)
    assert_not SemesterWritePolicy.allows?(semesters(:semester_next), :correction)
  end

  test "messages name the semester state and the allowed scope" do
    assert_equal "", SemesterWritePolicy.message_for(semesters(:semester_current))
    assert_equal "该学期为历史学期，已锁定只读；如需更正请联系超级管理员临时解锁。",
      SemesterWritePolicy.message_for(semesters(:semester_previous))
    assert_equal "下学期尚处于准备阶段，仅支持校历、年级科目、开班/复制/预留与排课调整；开课、考勤与成绩请在设为当前学期后操作。",
      SemesterWritePolicy.message_for(semesters(:semester_next))
    assert_equal "下学期仅支持准备类操作（校历、年级科目、开班/复制/预留、排课调整与预分班名单），不能执行该操作",
      SemesterWritePolicy.message_for(semesters(:semester_next), requirement: :preparation)

    beyond = create_beyond_semester
    assert_equal "该学期为更晚的未来学期，暂不可操作；请先启用紧邻的下学期。",
      SemesterWritePolicy.message_for(beyond)
    assert_equal "该学期为更晚的未来学期，暂不可操作；请先启用紧邻的下学期。",
      SemesterWritePolicy.message_for(beyond, requirement: :preparation)
    assert_equal "该学期不可操作", SemesterWritePolicy.message_for(nil)
  end

  private
    def create_beyond_semester
      Semester.create!(campuse: campuses(:campuse_1), name: "远期学期", seq: 9, calendar_type: "weekend")
    end
end
