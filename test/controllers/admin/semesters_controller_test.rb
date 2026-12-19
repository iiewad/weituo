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

  test "update refuses toggling the current flag; switching goes through the check flow" do
    put admin_semester_path(semesters(:semester_next)), params: { semester: { current: "1" } }

    assert_redirected_to admin_semesters_path
    assert_match "切换到下学期", flash[:alert]
    assert_not semesters(:semester_next).reload.current
    assert semesters(:semester_current).reload.current
  end

  test "destroy refuses a semester that still has classes" do
    semester = semesters(:semester_next)

    assert_no_difference -> { Semester.count } do
      delete admin_semester_path(semester)
    end

    assert_redirected_to admin_semesters_path
    assert_match "业务数据，不能删除", flash[:alert]
    assert Semester.exists?(semester.id)
  end

  test "destroy removes an empty future semester" do
    semester = campuses(:campuse_1).semesters.create!(name: "空未来学期", seq: 9)

    assert_difference -> { Semester.count }, -1 do
      delete admin_semester_path(semester)
    end

    assert_redirected_to admin_semesters_path
    assert_match "已删除", flash[:notice]
  end

  test "destroy refuses a semester with communication notes" do
    semester = semesters(:semester_next)
    note = CommunicationNote.create!(
      student: students(:student_7_1), campuse: campuses(:campuse_1), semester: semester,
      author: users(:one), happened_at: 1.day.ago, channel: "phone",
      student_issue: "待删除", parent_feedback: "", school_plan: "", score: 3
    )

    assert_no_difference -> { CommunicationNote.count } do
      delete admin_semester_path(semester)
    end

    assert_redirected_to admin_semesters_path
    assert_match "业务数据，不能删除", flash[:alert]
    assert CommunicationNote.exists?(note.id)
  end

  test "update refuses to change a semester's seq" do
    put admin_semester_path(semesters(:semester_next)), params: { semester: { seq: "7" } }

    assert_redirected_to admin_semesters_path
    assert_match "序号创建后不可修改", flash[:alert]
    assert_equal 3, semesters(:semester_next).reload.seq
  end

  test "update refuses any change to a historical semester" do
    previous = semesters(:semester_previous)

    put admin_semester_path(previous), params: { semester: { name: "改写历史" } }
    assert_redirected_to admin_semesters_path
    assert_match "已锁定只读", flash[:alert]
    assert_equal "current previous", previous.reload.name

    put admin_semester_path(previous), params: { semester: { current: "1" } }
    assert_redirected_to admin_semesters_path
    assert_match "已锁定只读", flash[:alert]
    assert_not previous.reload.current
  end

  test "update refuses switching the current flag backwards" do
    put admin_semester_path(semesters(:semester_previous)), params: { semester: { current: "1" } }

    assert_redirected_to admin_semesters_path
    assert_match "已锁定只读", flash[:alert]
    assert semesters(:semester_current).reload.current
    assert_not semesters(:semester_previous).reload.current
  end

  test "update refuses switching the current flag in any direction without the check flow" do
    semesters(:semester_current).update_columns(current: false)

    put admin_semester_path(semesters(:semester_previous)), params: { semester: { current: "1" } }
    assert_redirected_to admin_semesters_path
    assert_match "切换当前学期请通过", flash[:alert]

    put admin_semester_path(semesters(:semester_next)), params: { semester: { current: "1" } }
    assert_redirected_to admin_semesters_path
    assert_match "切换当前学期请通过", flash[:alert]
    assert_not semesters(:semester_next).reload.current
  end

  test "update refuses clearing the current semester flag" do
    put admin_semester_path(semesters(:semester_current)), params: { semester: { current: "0" } }

    assert_redirected_to admin_semesters_path
    assert_match "不能取消当前学期标记", flash[:alert]
    assert semesters(:semester_current).reload.current
  end

  test "update refuses a calendar type change on a beyond-next semester" do
    beyond = campuses(:campuse_1).semesters.create!(name: "下下学期", seq: 4, calendar_type: "weekend")

    put admin_semester_path(beyond), params: { semester: { calendar_type: "daily" } }
    assert_redirected_to admin_semesters_path
    assert_match "学期类型仅当前学期与下学期", flash[:alert]
    assert_equal "weekend", beyond.reload.calendar_type

    put admin_semester_path(beyond), params: { semester: { name: "改名未来学期" } }
    assert_redirected_to admin_semesters_path
    assert_match "学期已更新", flash[:notice]
    assert_equal "改名未来学期", beyond.reload.name
  end

  test "index hides actions for historical semesters" do
    get admin_semesters_path

    assert_response :success
    assert_select ".badge", text: "历史 · 已锁定"
    assert_select "input[type=submit][value='设为当前']", count: 0
    assert_select "label[for='drawer-semester-#{semesters(:semester_previous).id}']", count: 0
    assert_select "a[href='#{admin_semester_calendar_path(semester_id: semesters(:semester_previous).id)}']", text: "校历"
  end

  test "index 集成升年级与校历入口，侧边栏不再单列这两项" do
    get admin_semesters_path
    assert_response :success
    assert_select "a[href='#{admin_grade_promotion_path}']", text: "升年级"
    assert_select "a[href='#{admin_semester_calendar_path(semester_id: semesters(:semester_current).id)}']", text: "校历"

    assert_select "a.wt-side-link[href='#{admin_grade_promotion_path}']", count: 0
    assert_select "a.wt-side-link[href='#{admin_semester_calendar_path}']", count: 0
    assert_select "a.wt-side-link[href='#{admin_semesters_path}']", count: 1
  end

  # 阶段4：历史学期行「解锁 X 次 · 更正 N 条」
  test "index shows correction count badge on a historical semester" do
    semester = semesters(:semester_previous)
    SemesterAuditLog.create!(campuse: campuses(:campuse_1), actor: users(:one),
      event: "unlock", to_semester: semester, reason: "成绩", details: {})
    SemesterAuditLog.create!(campuse: campuses(:campuse_1), actor: users(:one),
      event: "corrected_write", to_semester: semester, reason: "成绩", details: { action: "成绩后台修正" })
    SemesterAuditLog.create!(campuse: campuses(:campuse_1), actor: users(:one),
      event: "corrected_write", to_semester: semester, reason: "成绩", details: { action: "考勤状态修改" })

    get admin_semesters_path
    assert_match "解锁 1 次 · 更正 2 条", response.body
  end

  test "index badge shows correction count alone when unlock events are missing" do
    semester = semesters(:semester_previous)
    SemesterAuditLog.create!(campuse: campuses(:campuse_1), actor: users(:one),
      event: "corrected_write", to_semester: semester, reason: "成绩", details: { action: "成绩后台修正" })

    get admin_semesters_path
    assert_match "更正 1 条", response.body
    assert_no_match "解锁 0 次", response.body
  end

  test "index marks the next semester as preparing with a switch entry" do
    get admin_semesters_path

    assert_response :success
    assert_select ".badge", text: "下学期 · 准备中"
    assert_select "a", text: "切换到下学期"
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
    campuses(:campuse_1).grade_subjects.create!(semester: semesters(:semester_next),
      grade: grades(:grade_7), subject: subjects(:math), times: 16)
    SemesterCalendarEntry.create!(semester: semesters(:semester_next), day_type: "saturday", date: Date.new(2027, 3, 6), seq: 1)
    SemesterCalendarEntry.create!(semester: semesters(:semester_next), day_type: "sunday", date: Date.new(2027, 3, 7), seq: 1)
    report = SemesterSwitchService.check(campuses(:campuse_1), semesters(:semester_next))
    post admin_semester_switch_commit_path, params: { semester_id: semesters(:semester_next).id,
          acknowledged: report.confirmations.map(&:key) }
    assert_redirected_to admin_semesters_path
    assert semesters(:semester_next).reload.current?

    get admin_semester_klasses_path

    assert_response :success
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_next).name)} ·/
    assert_select "h1 + p", text: /\A#{Regexp.escape(semesters(:semester_current).name)} ·/, count: 0
  end
end
