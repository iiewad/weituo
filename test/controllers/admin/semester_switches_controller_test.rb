require "test_helper"

# 阶段 2：切换确认页 / 切换提交 / 超管回退入口的控制器行为。
class Admin::SemesterSwitchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @campuse = campuses(:campuse_1)
    @current = semesters(:semester_current)
    @next = semesters(:semester_next)
  end

  test "confirm page renders switch sections and button" do
    prepare_next

    get admin_semester_switch_path(semester_id: @next.id)

    assert_response :success
    assert_select "input[type=submit][value*='确认切换到「#{@next.name}」并锁定「#{@current.name}」']"
    assert_select "h3", text: /切换时自动处理/
    # 新学期班级资源不全是待办确认项，勾选后才可切换
    assert_select "h3", text: /成为当前学期后的待办/
    assert_select "input[type=checkbox][name='acknowledged[]']"
    # 年级科目已配置，不应出现阻断面板
    assert_select "h3", text: "现在不能切换", count: 0
  end

  test "confirm page blocks when target lacks grade-subject config" do
    get admin_semester_switch_path(semester_id: @next.id)

    assert_response :success
    assert_select "h3", text: "现在不能切换"
    assert_select "li", text: /年级科目/
    assert_select "input[type=submit][disabled]"
  end

  test "confirm page refuses non-adjacent and current targets with Jade copy" do
    far = @campuse.semesters.create!(name: "下下学期", seq: 9, calendar_type: "weekend")

    get admin_semester_switch_path(semester_id: far.id)
    assert_select "li", text: /只能切换到紧邻的下学期/

    get admin_semester_switch_path(semester_id: @current.id)
    assert_select "li", text: /已经是当前学期/
  end

  test "create switches without acknowledgements is refused; with all acks it switches and audits" do
    prepare_next
    Reservation.create!(student: students(:student_7_1), semester: @next, subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG")

    report = SemesterSwitchService.check(@campuse, @next)
    assert_not_empty report.confirmations

    assert_no_difference "Semester.count" do
      post admin_semester_switch_commit_path, params: { semester_id: @next.id, acknowledged: [] }
    end
    assert_redirected_to admin_semester_switch_path(semester_id: @next.id)
    assert_match "未确认", flash[:alert]
    assert @current.reload.current?

    post admin_semester_switch_commit_path, params: { semester_id: @next.id,
          acknowledged: report.confirmations.map(&:key) }

    assert_redirected_to admin_semesters_path
    assert_match "已切换到「#{@next.name}」", flash[:notice]
    assert_match "当前学期待处理", flash[:notice]
    assert_predicate @next.reload, :current?
    assert_not @current.reload.current?
    assert_equal 0, ExamGradeCurrent.joins(:exam).where(exams: { semester_id: @current.id }).count

    log = SemesterAuditLog.recent.first
    assert_equal "switch", log.event
    assert_equal @next.id, log.to_semester_id
    assert_equal users(:one).id, log.actor_id
  end

  test "create refuses a far-future target" do
    far = @campuse.semesters.create!(name: "更晚学期", seq: 9, calendar_type: "weekend")

    post admin_semester_switch_commit_path, params: { semester_id: far.id, acknowledged: [] }

    assert_redirected_to admin_semester_switch_path(semester_id: far.id)
    assert_match "只能切换到紧邻的下学期", flash[:alert]
    assert @current.reload.current?
  end

  test "rollback pages are super-admin only" do
    sign_in_as users(:two)

    get admin_semester_switch_rollback_path
    assert_redirected_to admin_semesters_path
    assert_match "只有超级管理员", flash[:alert]

    post admin_semester_switch_rollback_commit_path, params: { reason: "试退" }
    assert_redirected_to admin_semesters_path
    assert_match "只有超级管理员", flash[:alert]
  end

  test "rollback requires a reason and flips back one step with audit" do
    prepare_next
    report = SemesterSwitchService.check(@campuse, @next)
    post admin_semester_switch_commit_path, params: { semester_id: @next.id,
          acknowledged: report.confirmations.map(&:key) }
    assert_predicate @next.reload, :current?

    post admin_semester_switch_rollback_commit_path, params: { reason: "  " }
    assert_redirected_to admin_semester_switch_rollback_path
    assert_match "必须填写原因", flash[:alert]
    assert @next.reload.current?

    post admin_semester_switch_rollback_commit_path, params: { reason: "误切换回退", confirm_data: "1" }

    assert_redirected_to admin_semesters_path
    assert_match "已退回当前学期「#{@current.name}」", flash[:notice]
    assert_predicate @current.reload, :current?
    assert_not @next.reload.current?

    log = SemesterAuditLog.recent.first
    assert_equal "rollback", log.event
    assert_equal "误切换回退", log.reason
  end

  # Jade 回退文案：确认页带执行数据数量与只读提示、成绩管理重设提示；成功提示同带考试句
  test "rollback confirm and success copy cover execution data and exam reset" do
    prepare_next
    report = SemesterSwitchService.check(@campuse, @next)
    post admin_semester_switch_commit_path, params: { semester_id: @next.id,
          acknowledged: report.confirmations.map(&:key) }

    sk = SemesterKlass.create!(campuse: @campuse, semester: @next, grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", seq: 11, times: 1)
    sk.create_courses
    ks = KlassStudent.create!(semester_klass: sk, student: students(:student_7_1), status: "in")
    Attendance.create!(course: sk.courses.first, klass_student: ks, status: "normal")
    exam = Exam.create!(campuse: @campuse, semester: @next, name: "回退前考试", grade_ids: [ 7 ])
    ExamRecord.create!(exam: exam, student: students(:student_7_1), grade: grades(:grade_7))

    get admin_semester_switch_rollback_path
    assert_response :success
    assert_select "p", text: /已有 1 条考勤、1 条成绩，回退后仍只读，更正需超管解锁/
    assert_select "li", text: /成绩管理/

    post admin_semester_switch_rollback_commit_path, params: { reason: "误切换回退", confirm_data: "1" }
    assert_redirected_to admin_semesters_path
    assert_match "「成绩管理」重新设置", flash[:notice]
  end

  test "rollback with leftover data needs explicit data confirmation" do
    prepare_next
    report = SemesterSwitchService.check(@campuse, @next)
    post admin_semester_switch_commit_path, params: { semester_id: @next.id,
          acknowledged: report.confirmations.map(&:key) }
    # 新学期（当前）产生待分班预留 → 退回前必须勾选数据确认
    Reservation.create!(student: students(:student_7_1), semester: @next, subject: subjects(:math),
      grade: grades(:grade_7), genre: "TG")

    post admin_semester_switch_rollback_commit_path, params: { reason: "试退" }
    assert_redirected_to admin_semester_switch_rollback_path
    assert_match "勾选确认", flash[:alert]
    assert @next.reload.current?

    post admin_semester_switch_rollback_commit_path, params: { reason: "试退", confirm_data: "1" }
    assert_redirected_to admin_semesters_path
    assert_match "已退回", flash[:notice]
    assert_predicate @current.reload, :current?
    # 预留数据保留，仅学期标记回退
    assert Reservation.exists?(student: students(:student_7_1), semester: @next)
  end

  test "rollback refuses when there is no previous semester" do
    # 当前学期已是最早学期（previous 之外没有更小的 seq…fixture previous 更早，先切两次到最早）
    prepare_next
    report = SemesterSwitchService.check(@campuse, @next)
    post admin_semester_switch_commit_path, params: { semester_id: @next.id,
          acknowledged: report.confirmations.map(&:key) }
    SemesterSwitchService.rollback!(campuse: @campuse, actor: users(:one), reason: "回到 current")
    SemesterSwitchService.rollback!(campuse: @campuse, actor: users(:one), reason: "回到 previous")

    get admin_semester_switch_rollback_path
    assert_response :success
    assert_select "*", text: /最早的学期，无法退回/

    post admin_semester_switch_rollback_commit_path, params: { reason: "再退" }
    assert_redirected_to admin_semesters_path
    assert_match "无法退回", flash[:alert]
  end

  private
    def prepare_next
      @campuse.grade_subjects.create!(semester: @next, grade: grades(:grade_7),
        subject: subjects(:math), times: 16)
      SemesterCalendarEntry.create!(semester: @next, day_type: "saturday", date: Date.new(2027, 3, 6), seq: 1)
      SemesterCalendarEntry.create!(semester: @next, day_type: "sunday", date: Date.new(2027, 3, 7), seq: 1)
    end
end
