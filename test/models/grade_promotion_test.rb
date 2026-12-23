require "test_helper"

# 阶段 5：年度升年级批次——学年边界、预览映射与留级勾选、执行幂等与审计。
class GradePromotionTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @actor = users(:one)
  end

  test "学年以 7 月 1 日为界" do
    assert_equal Date.new(2025, 7, 1), GradePromotion.academic_year_start(Date.new(2026, 6, 30))
    assert_equal Date.new(2026, 7, 1), GradePromotion.academic_year_start(Date.new(2026, 7, 1))
    assert_equal Date.new(2026, 7, 1), GradePromotion.academic_year_start(Date.new(2026, 12, 19))
    assert_equal "2026-2027 学年", GradePromotion.year_label(Date.new(2026, 7, 1))
  end

  test "预览包含年级目标映射、最高年级不动与保持不变人数" do
    preview = GradePromotion.preview(@campuse, date: Date.new(2026, 7, 1))

    assert_equal 3, preview.rows.size
    seventh = preview.rows.find { |row| row.grade.id == grades(:grade_7).id }
    assert_equal grades(:grade_8), seventh.next_grade
    assert seventh.promotable
    top = preview.rows.find { |row| row.grade.id == grades(:grade_9).id }
    assert_not top.promotable
    assert_equal 20, preview.promoted_total # 七、八年级各 10 名在册学员
    assert_equal 10, preview.unchanged_total # 九年级 10 名（最高年级不动）
  end

  test "预览按留级勾选调整人数并统计受影响的下学期预留" do
    held = [ students(:student_7_1).id, students(:student_8_1).id ]
    preview = GradePromotion.preview(@campuse, held_ids: held, date: Date.new(2026, 7, 1))

    assert_equal 2, preview.held_total
    assert_equal 18, preview.promoted_total
    assert_equal semesters(:semester_next), preview.target_semester

    Reservation.create!(student: students(:student_7_2), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_8), genre: "TG")
    Reservation.create!(student: students(:student_7_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_8), genre: "TG") # 已勾选留级，不计入

    preview = GradePromotion.preview(@campuse, held_ids: held, date: Date.new(2026, 7, 1))
    assert_equal 1, preview.affected_reservations
    assert_equal 1, preview.affected_pending
  end

  test "执行后学员升入映射年级，最高年级与留级学员保持不变且写审计" do
    held = students(:student_7_2)
    batch = GradePromotion.run!(campuse: @campuse, actor: @actor, held_ids: [ held.id ],
      date: Date.new(2026, 7, 1))

    assert_predicate batch, :executed?
    assert_equal 19, batch.promoted_count
    assert_equal 1, batch.held_count
    assert_equal students(:student_7_1).reload.grade, grades(:grade_8)
    assert_equal students(:student_8_1).reload.grade, grades(:grade_9)
    assert_equal held.reload.grade, grades(:grade_7) # 留级
    assert_equal grades(:grade_9), students(:student_9_1).reload.grade # 最高年级不动

    audit = SemesterAuditLog.recent.first
    assert_equal "grade_promotion", audit.event
    assert_equal @actor, audit.actor
    assert_equal semesters(:semester_next), audit.to_semester
    assert_equal 19, audit.details["promoted"]
    assert_equal 1, audit.details["held"]
  end

  test "升年级时同年级同名序号与目标年级冲突则顺延" do
    top = Student.create!(name: "升年级同名", campuse: @campuse, grade: grades(:grade_9))
    duplicate = Student.create!(name: "升年级同名", campuse: @campuse, grade: grades(:grade_8))
    assert_equal 1, duplicate.name_seq

    GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))

    assert_equal grades(:grade_9), duplicate.reload.grade
    assert_equal 2, duplicate.name_seq
    assert_equal 1, top.reload.name_seq
  end

  test "执行按年级从高到低，同一批次不会连升两级" do
    GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))

    assert_equal 8, students(:student_7_1).reload.grade.level
    assert_equal 9, students(:student_8_1).reload.grade.level
  end

  test "同学年重复执行为幂等只读，不再改动数据" do
    first = GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))
    promoted_at = first.reload.executed_at

    assert_no_changes -> { Student.where(grade_id: grades(:grade_8)).count } do
      again = GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 15))
      assert_equal promoted_at, again.executed_at
    end
    assert_equal 1, GradePromotion.where(campuse: @campuse).count
    assert_equal 1, SemesterAuditLog.where(event: "grade_promotion").count
  end

  test "并发双击：查批窗口撞唯一约束时整体回滚，幂等返回已执行批次且只写一次审计" do
    first = GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))

    # 模拟第二个请求在并发窗口内没读到已执行批次（首查返回 nil），
    # 直达 save! 撞 campuse×学年的唯一校验 / 唯一索引
    original = GradePromotion.method(:find_by)
    calls = 0
    GradePromotion.define_singleton_method(:find_by) do |*args, **kwargs|
      calls += 1
      calls == 1 ? nil : original.call(*args, **kwargs)
    end

    second = nil
    assert_no_changes -> { [ Student.where(grade_id: grades(:grade_8)).count,
                             Student.where(grade_id: grades(:grade_9)).count ] } do
      second = GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 2))
    end
    assert_equal first.id, second.id
    assert_equal 1, GradePromotion.where(campuse: @campuse).count
    assert_equal 1, SemesterAuditLog.where(event: "grade_promotion").count
  ensure
    GradePromotion.define_singleton_method(:find_by, original)
  end

  test "不同学年可各自执行批次" do
    GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))
    # 学员已全部到位后，下一学年从 2027-07-01 起可再执行
    next_year = GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2027, 7, 1))

    assert_predicate next_year, :executed?
    assert_equal 2, GradePromotion.where(campuse: @campuse).count
  end

  test "跳过已删除学员与未设年级学员" do
    deleted = students(:student_7_3)
    deleted.soft_delete!
    no_grade = Student.create!(name: "无年级学员", campuse: @campuse)

    GradePromotion.run!(campuse: @campuse, actor: @actor, date: Date.new(2026, 7, 1))

    assert_equal grades(:grade_7), deleted.reload.grade
    assert_nil no_grade.reload.grade_id
  end

  test "断档年级（没有高一级映射）保持不变" do
    campuse = Campuse.create!(school: schools(:school_1), name: "断档校区")
    grade = campuse.grades.create!(level: 7, name: "七年级")
    campuse.grades.create!(level: 9, name: "九年级")
    student = Student.create!(name: "断档学员", campuse: campuse, grade: grade)

    preview = GradePromotion.preview(campuse, date: Date.new(2026, 7, 1))
    assert_equal 0, preview.promoted_total
    assert_equal 1, preview.unchanged_total
    assert_nil GradePromotion.run!(campuse: campuse, actor: @actor, date: Date.new(2026, 7, 1)).target_semester

    assert_equal grade, student.reload.grade
  end
end
