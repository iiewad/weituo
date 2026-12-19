require "test_helper"

# 阶段 2：切换服务与结学期检查——紧邻校验、阻断/确认/提示分组、切换事务、超管回退。
class SemesterSwitchServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @current = semesters(:semester_current)
    @next = semesters(:semester_next)
    @actor = users(:one)
  end

  test "只有紧邻下学期可以作为切换目标" do
    past = SemesterSwitchService.check(@campuse, semesters(:semester_previous))
    assert past.blocked?
    assert_equal "target_invalid", past.blockers.first.key
    assert_match "历史学期", past.blockers.first.label

    far = Semester.create!(campuse: @campuse, name: "更晚学期", seq: 9, calendar_type: "weekend")
    later = SemesterSwitchService.check(@campuse, far)
    assert later.blocked?
    assert_match "只能切换到紧邻的下学期", later.blockers.first.label

    same = SemesterSwitchService.check(@campuse, @current)
    assert_equal "already_current", same.blockers.first.key
  end

  test "当前学期之后没有学期时提示先创建下学期" do
    @next.update_column(:seq, 0)
    report = SemesterSwitchService.check(@campuse, @next)
    assert report.blocked?
    assert_match "请先到", report.blockers.first.label
  end

  test "目标学期缺年级科目配置为阻断项" do
    report = SemesterSwitchService.check(@campuse, @next)
    assert_includes report.blockers.map(&:key), "no_grade_subjects"
    assert_match "年级科目", report.blockers.find { |c| c.key == "no_grade_subjects" }.label
  end

  test "需确认项未全部勾选时阻断，勾选后不再阻断" do
    prepare_target

    report = SemesterSwitchService.check(@campuse, @next)
    assert_empty report.blockers.reject { |c| c.key == "missing_ack" }
    assert_predicate report, :blocked?
    assert_includes report.blockers.map(&:key), "missing_ack"
    assert_not_empty report.confirmations

    second = SemesterSwitchService.check(@campuse, @next, acknowledged: report.confirmations.map(&:key))
    assert_not second.blocked?, "unexpected blockers: #{second.blockers.map(&:label)}"
    assert second.confirmations.any?
  end

  test "切换事务翻转当前学期、关闭旧考试指针并写审计" do
    prepare_target
    reservation = Reservation.create!(student: students(:student_7_1), semester: @next,
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG")
    assert_equal 3, ExamGradeCurrent.joins(:exam).where(exams: { semester_id: @current.id }).count

    report = SemesterSwitchService.check(@campuse, @next)
    report = SemesterSwitchService.check(@campuse, @next, acknowledged: report.confirmations.map(&:key))
    kind, summary = SemesterSwitchService.switch!(campuse: @campuse, target: @next, actor: @actor, report:)

    assert_equal :ok, kind
    assert_equal @current.id, summary.old.id
    assert_equal 3, summary.closed_exam_pointers
    assert_equal 1, summary.carryover_pending
    assert_predicate @next.reload, :current?
    assert_not @current.reload.current?
    assert_equal @next, Semester.effective_current(@campuse.id)
    assert_equal 0, ExamGradeCurrent.joins(:exam).where(exams: { semester_id: @current.id }).count
    assert_nil reservation.reload.semester_klass_id # pending 预留不删不迁

    log = SemesterAuditLog.recent.first
    assert_equal "switch", log.event
    assert_equal @current.id, log.from_semester_id
    assert_equal @next.id, log.to_semester_id
    assert_equal @actor.id, log.actor_id
    assert_equal 3, log.details["closed_exam_pointers"]
    assert log.details["readonly"].key?("klasses")
  end

  test "锁内紧邻校验兜底：检查通过后目标不再紧邻时拒绝切换" do
    prepare_target
    report = SemesterSwitchService.check(@campuse, @next)
    report = SemesterSwitchService.check(@campuse, @next, acknowledged: report.confirmations.map(&:key))
    assert_not report.blocked?

    # 模拟并发：检查之后出现更近的下一个学期，目标不再紧邻
    @next.update_column(:seq, 5)
    Semester.create!(campuse: @campuse, name: "插队学期", seq: 4, calendar_type: "weekend")

    kind, recheck = SemesterSwitchService.switch!(campuse: @campuse, target: @next, actor: @actor, report:)
    assert_equal :blocked, kind
    assert_match "只能切换到紧邻的下学期", recheck.blockers.first.label
    assert_predicate @current.reload, :current?
    assert_equal 0, SemesterAuditLog.where(event: "switch").count
  end

  test "回退：逐级退一步、必填原因写入审计，无上一学期时拒绝" do
    prepare_target
    report = SemesterSwitchService.check(@campuse, @next)
    SemesterSwitchService.switch!(campuse: @campuse, target: @next, actor: @actor,
      report: SemesterSwitchService.check(@campuse, @next, acknowledged: report.confirmations.map(&:key)))

    info = SemesterSwitchService.rollback_check(@campuse)
    assert_equal @current.id, info[:previous].id
    assert info[:data_counts].key?(:klasses)

    kind, summary = SemesterSwitchService.rollback!(campuse: @campuse, actor: @actor, reason: "误操作回退")
    assert_equal :ok, kind
    assert_predicate @current.reload, :current?
    assert_not @next.reload.current?
    assert_equal @current, summary.target

    log = SemesterAuditLog.recent.first
    assert_equal "rollback", log.event
    assert_equal "误操作回退", log.reason
    assert_equal @next.id, log.from_semester_id
    assert log.details["leftover_data"].key?("exams")

    kind2, = SemesterSwitchService.rollback!(campuse: @campuse, actor: @actor, reason: "再退一步")
    assert_equal :ok, kind2
    assert_predicate semesters(:semester_previous).reload, :current?

    assert_nil SemesterSwitchService.rollback_check(@campuse)[:previous]
    assert_equal [ :invalid, nil ], SemesterSwitchService.rollback!(campuse: @campuse, actor: @actor, reason: "无处可退")
  end

  test "阶段5：本学年升年级批次未执行且下学期年级不符时强警告并带去执行入口" do
    prepare_target
    Reservation.create!(student: students(:student_7_1), semester: @next,
      subject: subjects(:math), grade: grades(:grade_8), genre: "TG") # 预留指向高一年级，学员未升

    report = SemesterSwitchService.check(@campuse, @next)
    check = report.confirmations.find { |c| c.key == "promotion_not_run" }
    assert check, "expected promotion_not_run confirm, got #{report.confirmations.map(&:key)}"
    assert_equal "还有学员尚未完成本学年升年级，下学期高年级班级与预留将无法入班，请先执行升年级。", check.detail
    assert_match "/admin/grade_promotion", check.href
    # 不阻断：只是需确认项
    assert_empty report.blockers.reject { |c| c.key == "missing_ack" }

    # 待分班未升级仍为仅提示，且文案不再声称 7 月 1 日自动升年级
    notice = report.notices.find { |c| c.key == "not_promoted" }
    assert notice
    assert_not_includes notice.detail, "7 月 1 日"
    assert_includes notice.detail, "升年级"

    GradePromotion.run!(campuse: @campuse, actor: @actor)
    after = SemesterSwitchService.check(@campuse, @next)
    assert_nil after.confirmations.find { |c| c.key == "promotion_not_run" }
    assert_nil after.notices.find { |c| c.key == "not_promoted" }
  end

  private
    def prepare_target
      GradeSubject.create!(campuse: @campuse, semester: @next, grade: grades(:grade_7),
        subject: subjects(:math), times: 16)
      SemesterCalendarEntry.create!(semester: @next, day_type: "saturday", date: Date.new(2027, 3, 6), seq: 1)
      SemesterCalendarEntry.create!(semester: @next, day_type: "sunday", date: Date.new(2027, 3, 7), seq: 1)
    end
end
