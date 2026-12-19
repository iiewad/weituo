require "test_helper"

# 阶段 5 P1：意向登记与「转预留」——学期窗口、年级校验、幂等跳过与生成预留字段。
class StudentIntentionServiceTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @current = semesters(:semester_current)
    @next = semesters(:semester_next)
    @actor = users(:one)
    @student = students(:student_7_1)
    @subject = subjects(:math)
  end

  test "upsert 登记意向并按唯一键更新" do
    result = upsert(intention: "pending", note: "等家长确认")
    assert_equal :ok, result.kind
    record = result.intention
    assert_equal @current.id, record.source_semester_id
    assert_equal @next.id, record.target_semester_id
    assert_equal @actor.id, record.updated_by_id
    assert_equal "等家长确认", record.note

    second = upsert(intention: "continue")
    assert_equal :ok, second.kind
    assert_equal 1, StudentIntention.count
    assert_equal "continue", second.intention.intention
    assert_nil second.intention.reload.note
  end

  test "非法意向值被拒绝" do
    result = upsert(intention: "hold")
    assert_equal :invalid_intention, result.kind
    assert_match "续报 / 待定 / 不续报", result.message
    assert_equal 0, StudentIntention.count
  end

  test "没有紧邻下学期时拒绝登记" do
    @current.update!(seq: 9) # 当前学期变成最后一个学期，没有下学期
    result = upsert(intention: "continue")
    assert_equal :invalid_semester, result.kind
    assert_equal "仅可为当前学期的下学期登记意向或预登记。", result.message
  end

  test "转预留需先完成升年级：年级不符按 X/Y 拒绝" do
    record = upsert(intention: "continue").intention
    # 学员仍在七年级，目标年级（来源班级 +1）是八年级
    result = StudentIntentionService.convert(record, actor: @actor)
    assert_equal :grade_mismatch, result.kind
    assert_equal "学员当前年级为 七年级，与目标年级 八年级 不一致；如为留级学员，请先确认学员年级，或在目标年级班级页登记预留。", result.message
    assert_equal 0, Reservation.count
  end

  test "升年级后转预留成功，字段沿用来源班级口径" do
    record = upsert(intention: "continue").intention
    GradePromotion.run!(campuse: @campuse, actor: @actor)
    assert_equal grades(:grade_8), @student.reload.grade

    result = StudentIntentionService.convert(record, actor: @actor)
    assert_equal :created, result.kind
    assert_equal "已生成下学期预留。", result.message

    reservation = result.reservation
    assert_equal @next.id, reservation.semester_id
    assert_equal @student.id, reservation.student_id
    assert_equal @subject.id, reservation.subject_id
    assert_equal grades(:grade_8).id, reservation.grade_id
    assert_equal semester_klasses(:sk_math_2).genre, reservation.genre
    assert_equal @current.id, reservation.source_semester_id
    assert_equal semester_klasses(:sk_math_2).id, reservation.source_semester_klass_id
    assert_nil reservation.semester_klass_id # 待分班
  end

  test "已有同科目预留时跳过" do
    record = upsert(intention: "continue").intention
    GradePromotion.run!(campuse: @campuse, actor: @actor)
    existing = Reservation.create!(student: @student, semester: @next, subject: @subject,
      grade: grades(:grade_8), genre: "TG")

    result = StudentIntentionService.convert(record, actor: @actor)
    assert_equal :skipped, result.kind
    assert_equal "已有同科目预留，已跳过。", result.message
    assert_equal existing.id, result.reservation.id
    assert_equal 1, Reservation.count
  end

  test "非续报意向不能转预留" do
    record = upsert(intention: "discontinue").intention
    result = StudentIntentionService.convert(record, actor: @actor)
    assert_equal :not_continuing, result.kind
    assert_match "不续报学员不进入下学期预留名单", result.message
    assert_equal 0, Reservation.count
  end

  test "切换学期后旧意向只读：目标学期不再是下学期被拒绝" do
    record = upsert(intention: "continue").intention
    far = Semester.create!(campuse: @campuse, name: "更晚学期", seq: 4, calendar_type: "weekend")
    @next.update!(current: true) # 模拟切学期：原下学期成为当前学期，意向目标随历史锁定

    result = StudentIntentionService.convert(record, actor: @actor)
    assert_equal :invalid_semester, result.kind
    assert_equal "仅可为当前学期的下学期登记意向或预登记。", result.message

    again = StudentIntentionService.upsert(student: @student, subject: @subject,
      intention: "discontinue", note: nil, actor: @actor)
    assert_equal :ok, again.kind
    assert_equal far.id, again.intention.target_semester_id # 新窗口：切学期后的下学期
  end

  test "预登记：未入班学员直接建下学期预留，源班级为空" do
    fresh = Student.create!(name: "预登记新生", campuse: @campuse, grade: grades(:grade_7),
      gender: "male", created_by: @actor)
    result = StudentIntentionService.pre_register(student: fresh, subject: @subject, genre: "XZ", actor: @actor)

    assert_equal :created, result.kind
    assert_equal "该学员当前学期未入班，已登记为下学期预登记（不进入本学期名单与统计）。", result.message
    reservation = result.reservation
    assert_equal @next.id, reservation.semester_id
    assert_equal grades(:grade_7).id, reservation.grade_id
    assert_equal "XZ", reservation.genre
    assert_equal @current.id, reservation.source_semester_id
    assert_nil reservation.source_semester_klass_id
    assert_nil reservation.semester_klass_id
  end

  test "预登记：当前学期已入班学员被拒绝，改走意向转预留" do
    result = StudentIntentionService.pre_register(student: @student, subject: subjects(:eng),
      genre: "TG", actor: @actor)
    assert_equal :already_enrolled, result.kind
    assert_equal "该学员当前学期已入班，请通过下学期意向转预留。", result.message
    assert_equal 0, Reservation.count
  end

  test "预登记：未入班学员已有同科目预留跳过、班型非法拒绝" do
    fresh = students(:student_9_1) # 未在当前学期入班
    result = StudentIntentionService.pre_register(student: fresh, subject: @subject, genre: "TG", actor: @actor)
    assert_equal :created, result.kind

    second = StudentIntentionService.pre_register(student: fresh, subject: @subject, genre: "XZ", actor: @actor)
    assert_equal :skipped, second.kind
    assert_equal "已有同科目预留，已跳过。", second.message
    assert_equal 1, Reservation.count

    bad = StudentIntentionService.pre_register(student: fresh, subject: subjects(:eng), genre: "XX", actor: @actor)
    assert_equal :invalid_genre, bad.kind
    assert_equal "请选择目标班型。", bad.message
  end

  test "预登记：没有下学期或学员无年级被拒绝" do
    @current.update!(seq: 9)
    result = StudentIntentionService.pre_register(student: @student, subject: @subject, genre: "TG", actor: @actor)
    assert_equal :invalid_semester, result.kind
    assert_equal "仅可为当前学期的下学期登记意向或预登记。", result.message

    @current.update!(seq: 2)
    fresh = students(:student_9_1)
    fresh.update_column(:grade_id, nil)
    missing = StudentIntentionService.pre_register(student: fresh, subject: @subject, genre: "TG", actor: @actor)
    assert_equal :missing_grade, missing.kind
    assert_equal 0, Reservation.count
  end

  private
    def upsert(intention:, note: nil)
      StudentIntentionService.upsert(student: @student, subject: @subject,
        intention: intention, note: note, actor: @actor)
    end
end
