require "test_helper"

class SemesterTest < ActiveSupport::TestCase
  test "current returns the flagged semester" do
    assert_equal semesters(:semester_current), Semester.current(campuses(:campuse_1).id)
  end

  test "current and history when no semester is flagged" do
    Semester.update_all(current: false)

    assert_nil Semester.current(campuses(:campuse_1).id)
    assert_empty Semester.history(campuses(:campuse_1).id).to_a
  end

  test "effective_current falls back to the smallest seq when no semester is flagged" do
    Semester.update_all(current: false)

    assert_nil Semester.current(campuses(:campuse_1).id)
    assert_equal semesters(:semester_previous), Semester.effective_current(campuses(:campuse_1).id)
  end

  test "database rejects more than one current semester in the same campuse" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      semesters(:semester_next).update_columns(current: true)
    end
  end

  test "seq must be a positive integer" do
    semester = Semester.new(campuse: campuses(:campuse_1), name: "非法序号", seq: 0)

    assert_not semester.valid?
    assert semester.errors[:seq].any?
  end

  test "history" do
    Semester.create!(campuse_id: campuses(:campuse_1).id, name: "临时", seq: 4, current: true)

    assert_equal [ semesters(:semester_next), semesters(:semester_current), semesters(:semester_previous) ],
      Semester.history(campuses(:campuse_1).id)
  end

  test "related_previous_semester" do
    assert_equal semesters(:semester_previous), semesters(:semester_current).related_previous_semester
  end

  test "related_history_semesters" do
    assert_equal [ semesters(:semester_previous) ], semesters(:semester_current).related_history_semesters
  end

  test "related_next_semester" do
    assert_equal semesters(:semester_current), semesters(:semester_previous).related_next_semester
  end

  test "related semesters follow seq order" do
    current = semesters(:semester_current)
    overlapping = Semester.create!(campuse: campuses(:campuse_1), name: "重叠学期", seq: 4)
    gap = Semester.create!(campuse: campuses(:campuse_1), name: "空档学期", seq: 5)

    assert_equal semesters(:semester_next), current.related_next_semester
    assert_equal overlapping, semesters(:semester_next).related_next_semester
    assert_equal gap, overlapping.related_next_semester
    assert_equal overlapping, gap.related_previous_semester
    assert_equal [ overlapping, semesters(:semester_next), current, semesters(:semester_previous) ],
      gap.related_history_semesters.to_a
  end

  test "related semesters never cross campuses" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_next = other_campuse.semesters.create!(name: "其他下学期", seq: 1)

    assert_nil semesters(:semester_next).related_next_semester
    assert_nil other_next.related_next_semester
    assert_equal [ semesters(:semester_previous) ], semesters(:semester_current).related_history_semesters
  end

  test "flagging current unsets the previous flag within the campuse" do
    semesters(:semester_next).update!(current: true)

    assert_equal semesters(:semester_next), Semester.current(campuses(:campuse_1).id)
    assert_not semesters(:semester_current).reload.current
  end

  test "creating the first semester of a campuse makes it current" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    semester = other_campuse.semesters.create!(name: "首个学期", seq: 1)

    assert semester.reload.current
    assert_equal semester, Semester.current(other_campuse.id)
  end

  test "destroying the current semester is rejected" do
    semester = semesters(:semester_current)

    assert_not semester.destroy
    assert_includes semester.errors.full_messages.join, "当前学期不能删除"
    assert_equal semester, Semester.current(campuses(:campuse_1).id)
  end

  # 阶段4：超管临时解锁生命周期
  test "unlock requires a historical semester and a reason" do
    semester = semesters(:semester_current)
    outcome, message = semester.unlock_for_correction!(users(:one), "成绩")
    assert_equal :rejected, outcome
    assert_equal "仅超级管理员可以临时解锁历史学期。", message

    historical = semesters(:semester_previous)
    outcome, message = historical.unlock_for_correction!(users(:one), " ")
    assert_equal :rejected, outcome
    assert_equal "请填写解锁更正的原因。", message
    assert_nil historical.reload.unlocked_at
  end

  test "unlock sets window fields and writes an unlock audit entry" do
    historical = semesters(:semester_previous)

    outcome, message = historical.unlock_for_correction!(users(:one), "名单")
    assert_equal :ok, outcome
    assert_match "已临时解锁", message
    historical.reload
    assert historical.unlocked_at > 1.minute.ago
    assert_equal "名单", historical.unlock_reason
    assert_equal users(:one), historical.unlock_actor
    assert_in_delta (Time.current + Semester::UNLOCK_TTL).to_i, historical.unlock_expires_at.to_i, 2

    audit = SemesterAuditLog.recent.first
    assert_equal "unlock", audit.event
    assert_equal historical, audit.to_semester
    assert_equal "名单", audit.reason
    assert_equal (Semester::UNLOCK_TTL / 1.minute).to_i, audit.details["ttl_minutes"]
  end

  test "a valid unlock cannot be replaced before relocking" do
    historical = semesters(:semester_previous)
    historical.unlock_for_correction!(users(:one), "考勤")

    outcome, message = historical.unlock_for_correction!(users(:one), "成绩")
    assert_equal :rejected, outcome
    assert_equal "该学期已处于临时解锁状态，请先重新锁定。", message
    assert_equal "考勤", historical.reload.unlock_reason
  end

  test "manual relock clears fields and writes a relock audit entry" do
    historical = semesters(:semester_previous)
    historical.unlock_for_correction!(users(:one), "排除")

    outcome, message = historical.relock!(actor: users(:one))
    assert_equal :ok, outcome
    assert_match "已重新锁定", message
    historical.reload
    assert_nil historical.unlocked_at
    assert_nil historical.unlock_reason
    assert_nil historical.unlock_actor_id

    audit = SemesterAuditLog.recent.first
    assert_equal "relock", audit.event
    assert_not audit.details["auto"]
    # Jade：手动重锁也记到期时间与落定时间
    assert audit.details["expires_at"].present?
    assert audit.details["settled_at"].present?
  end

  test "relock on an unlocked semester is rejected" do
    outcome, message = semesters(:semester_previous).relock!(actor: users(:one))
    assert_equal :rejected, outcome
    assert_equal "该学期当前未处于临时解锁状态。", message
  end

  test "expired unlock settles as an automatic relock audit" do
    historical = semesters(:semester_previous)
    historical.unlock_for_correction!(users(:one), "成绩")
    historical.update_columns(unlocked_at: (Semester::UNLOCK_TTL + 1.minute).ago)

    assert_not historical.correction_unlocked?
    historical.reload
    assert_nil historical.unlocked_at

    audit = SemesterAuditLog.recent.first
    assert_equal "relock", audit.event
    assert_equal true, audit.details["auto"]
    assert_equal users(:one), audit.actor
    # Jade：审计同时记到期时间与落定时间
    assert_operator Time.parse(audit.details["expires_at"]), :<, Time.parse(audit.details["settled_at"])
  end

  test "destroying a historical semester is rejected" do
    semester = semesters(:semester_previous)

    assert_not semester.destroy
    assert_includes semester.errors.full_messages.join, "历史学期已锁定，不能删除"
  end

  test "destroying a semester with business data is rejected and an empty future semester can go" do
    campuse = Campuse.create!(name: "数据校区", school: schools(:school_1))
    campuse.semesters.create!(name: "首个学期", seq: 1)
    future = campuse.semesters.create!(name: "下学期", seq: 2)
    empty_next = campuse.semesters.create!(name: "更晚空学期", seq: 3)
    future.semester_calendar_entries.create!(seq: 1, day_type: "saturday", date: Date.new(2027, 9, 4))

    assert_not future.destroy
    assert_includes future.errors.full_messages.join, "不能删除"
    assert_equal 2, Semester.where(campuse_id: campuse.id, seq: [ 2, 3 ]).count

    empty_next.destroy!
    assert_nil Semester.find_by(id: empty_next.id)
  end

  test "weekend calendar resolves saturday and sunday with default next day and exceptions" do
    semester = semesters(:semester_current)

    assert semester.weekend?
    assert_equal Date.new(2026, 9, 5), semester.calendar_date_for(1, "saturday")
    # 周日留空默认取周六次日
    assert_equal Date.new(2026, 9, 6), semester.calendar_date_for(1, "sunday")
    # 周末单独录入的周日日期优先于默认次日
    assert_equal Date.new(2026, 9, 12), semester.calendar_date_for(2, "saturday")
    assert_equal Date.new(2026, 9, 20), semester.calendar_date_for(2, "sunday")
    assert_nil semester.calendar_date_for(1, nil)
    assert_nil semester.calendar_date_for(99, "saturday")
  end

  test "weekend calendar dates merge sunday exceptions over the default next day" do
    semester = semesters(:semester_current)

    assert_equal(
      { 1 => Date.new(2026, 9, 5), 2 => Date.new(2026, 9, 12), 3 => Date.new(2026, 9, 19) },
      semester.calendar_dates_for("saturday")
    )
    assert_equal(
      { 1 => Date.new(2026, 9, 6), 2 => Date.new(2026, 9, 20), 3 => Date.new(2026, 9, 20) },
      semester.calendar_dates_for("sunday")
    )
  end

  test "daily semester reads phase entries without fallback" do
    semester = Semester.create!(
      campuse: campuses(:campuse_1), name: "2027 寒假学期", seq: 9, calendar_type: "daily"
    )
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase1", date: Date.new(2027, 1, 20))
    semester.semester_calendar_entries.create!(seq: 1, day_type: "phase2", date: Date.new(2027, 2, 20))
    semester.semester_calendar_entries.create!(seq: 2, day_type: "phase1", date: Date.new(2027, 1, 21))

    assert semester.daily?
    assert_equal Date.new(2027, 1, 20), semester.calendar_date_for(1, "phase1")
    assert_equal Date.new(2027, 2, 20), semester.calendar_date_for(1, "phase2")
    assert_nil semester.calendar_date_for(2, "phase2")
    assert_equal(
      { 1 => Date.new(2027, 1, 20), 2 => Date.new(2027, 1, 21) },
      semester.calendar_dates_for("phase1")
    )
    assert_equal({ 1 => Date.new(2027, 2, 20) }, semester.calendar_dates_for("phase2"))
  end

  test "calendar type cannot change while entries exist" do
    semester = semesters(:semester_current)

    assert_not semester.update(calendar_type: "daily")
    assert_includes semester.errors[:calendar_type], "该学期已有校历记录，请先清空校历再切换学期类型"

    semester.semester_calendar_entries.delete_all
    assert semester.update(calendar_type: "daily")
    assert semester.reload.daily?
  end

  test "calendar type can change when no entries exist" do
    semester = Semester.create!(campuse: campuses(:campuse_1), name: "空学期", seq: 9)

    assert semester.update(calendar_type: "daily")
  end
end
