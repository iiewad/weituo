require "test_helper"

class AttendanceTest < ActiveSupport::TestCase
  # before_create :check_course_started
  test "create attendance" do
    course = semester_klasses(:sk_math_1).courses.first
    attendance = course.attendances.new(
      klass_student_id: klass_students(:ks_1).id
    )
    assert attendance.valid?
    assert attendance.status == "normal"
  end

  test "mark absent" do
    ks = klass_students(:ks_1)
    course = semester_klasses(:sk_math_1).courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by(klass_student_id: ks.id)
    attendance.mark_absent!
    assert_equal "absent", attendance.status
    attendance.mark_filled!
    assert_equal "filled", attendance.status
  end

  test "one attendance per klass student and course" do
    course = courses(:sk_1_course_1)
    ks = klass_students(:ks_1)
    course.attendances.create!(klass_student: ks)

    duplicate = course.attendances.new(klass_student: ks)
    assert_not duplicate.valid?
    assert duplicate.errors[:klass_student_id].any?
  end

  test "mark personal leave and sick leave after course started" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    attendance.mark_personal_leave!
    assert_equal "personal_leave", attendance.status

    attendance.mark_filled!
    attendance.mark_sick_leave!
    assert_equal "sick_leave", attendance.status
  end

  test "mark quit only cascades to later started courses" do
    course = courses(:sk_1_course_1)
    later = courses(:sk_1_course_2)
    course.start!
    later.start!
    attendance = attendance_for(course)

    attendance.mark_quit!

    assert_equal "quit", attendance.status
    assert_equal "out", klass_students(:ks_1).reload.status
    assert_equal "quit", attendance_for(later).status
    assert_nil courses(:sk_1_course_3).attendances.find_by(klass_student: klass_students(:ks_1))
  end

  test "mark transfer preserves existing later attendance and only fills missing rows" do
    course = courses(:sk_1_course_1)
    later = courses(:sk_1_course_2)
    course.start!
    later.start!
    attendance = attendance_for(course)
    attendance_for(later).update!(status: "absent")

    attendance.mark_transfer!

    assert_equal "transfer", attendance.status
    assert_equal "transfer", klass_students(:ks_1).reload.status
    # 已有真实考勤不被覆盖
    assert_equal "absent", attendance_for(later).reload.status

    # 转出后新开的课次才补「转出」标记
    third = courses(:sk_1_course_3)
    third.start!
    assert_equal "transfer", third.attendances.find_by!(klass_student: klass_students(:ks_1)).status
  end

  test "mark transfer turns later untouched attendance rows into transfer" do
    klass = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)
    # 班级已开课至第 3 课：开课自动生成空行（默认 normal、无操作人），没有人工录入
    (1..3).each { |seq| klass.courses.find_by!(seq: seq).start! }

    klass.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: ks.id).mark_transfer!

    assert_equal "transfer", klass.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: ks.id).status
  end

  test "mark transfer preserves manually marked later attendance" do
    klass = semester_klasses(:sk_math_1)
    ks = klass_students(:ks_1)
    (1..3).each { |seq| klass.courses.find_by!(seq: seq).start! }
    later = klass.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: ks.id)
    later.update!(marked_by: users(:one))

    klass.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: ks.id).mark_transfer!

    assert_equal "normal", later.reload.status
  end

  test "a cascade failure rolls back the quit status and enrollment" do
    course = courses(:sk_1_course_1)
    later = courses(:sk_1_course_2)
    course.start!
    later.start!
    attendance = attendance_for(course)

    original = KlassStudent.method(:active)
    KlassStudent.define_singleton_method(:active) { |*| raise "cascade boom" }
    begin
      assert_raises(RuntimeError) { attendance.mark_quit! }
    ensure
      KlassStudent.define_singleton_method(:active, original)
    end

    assert_equal "normal", attendance.reload.status
    assert_equal "normal", attendance_for(later).status
    assert_equal "in", klass_students(:ks_1).reload.status
  end

  test "all transitions require a started course" do
    course = courses(:sk_1_course_2)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_1))

    %w[absent personal_leave sick_leave quit transfer].each do |status|
      assert_raises(AASM::InvalidTransition) { attendance.public_send("mark_#{status}!") }
    end
    assert_equal "normal", attendance.reload.status
  end

  test "mark normal restores mistaken absence, leave and filled" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    %w[absent personal_leave sick_leave].each do |status|
      attendance.public_send("mark_#{status}!")
      attendance.mark_normal!
      assert_equal "normal", attendance.status
    end

    attendance.mark_absent!
    attendance.mark_filled!
    attendance.mark_normal!
    assert_equal "normal", attendance.status
  end

  test "mark normal is not allowed from quit or transfer" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    attendance.mark_quit!
    assert_raises(AASM::InvalidTransition) { attendance.mark_normal! }
    assert_equal "quit", attendance.reload.status
  end

  test "transfer is terminal and cannot be marked quit" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    attendance.mark_transfer!

    assert_raises(AASM::InvalidTransition) { attendance.mark_quit! }
    assert_equal "transfer", attendance.reload.status
    assert_equal "transfer", klass_students(:ks_1).reload.status
  end

  test "an auto-generated transfer_in is read-only but can be transferred back" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)
    # 自动生成的转入行：课次早于入班课次
    klass_students(:ks_1).update!(transfer_source_klass: semester_klasses(:sk_math_2), transfer_in_seq: 2)
    attendance.update!(status: "transfer_in")

    %w[normal absent personal_leave sick_leave filled quit].each do |status|
      assert_raises(AASM::InvalidTransition) { attendance.public_send("mark_#{status}!") }
      assert_equal "transfer_in", attendance.reload.status
    end

    # 反向转回原班：转入行本来就没在本班就读，可直接转出
    attendance.mark_transfer!
    assert_equal "transfer", attendance.reload.status
  end

  test "a real transfer cannot be restored to normal" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance_for(course).mark_transfer!

    assert_equal "transfer", attendance_for(course).reload.status
    assert_raises(AASM::InvalidTransition) { attendance_for(course).mark_normal! }
  end

  test "filled is not allowed from quit or transfer" do
    course = courses(:sk_1_course_1)
    later = courses(:sk_1_course_2)
    course.start!
    later.start!
    attendance = attendance_for(course)

    attendance.mark_quit!
    assert_raises(AASM::InvalidTransition) { attendance.mark_filled! }
    assert_equal "quit", attendance.reload.status

    klass_students(:ks_1).reinstate!
    later_attendance = attendance_for(later)
    later_attendance.mark_transfer!
    assert_raises(AASM::InvalidTransition) { later_attendance.mark_filled! }
    assert_equal "transfer", later_attendance.reload.status
  end

  test "personal leave can still be marked quit" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    attendance.mark_personal_leave!
    attendance.mark_quit!

    assert_equal "quit", attendance.status
    assert_equal "out", klass_students(:ks_1).reload.status
  end

  test "sick leave can still be marked transfer" do
    course = courses(:sk_1_course_1)
    course.start!
    attendance = attendance_for(course)

    attendance.mark_sick_leave!
    attendance.mark_transfer!

    assert_equal "transfer", attendance.status
    assert_equal "transfer", klass_students(:ks_1).reload.status
  end

  test "makeup time label prefers registered time and falls back to course date" do
    course = courses(:sk_1_course_1)
    course.start!
    course.update!(start_date: Date.new(2026, 12, 25))
    attendance = attendance_for(course)
    attendance.update!(makeup_at: Time.zone.local(2026, 12, 25, 18, 30))

    assert_equal "2026-12-25 18:30", attendance.makeup_time_label
    assert_equal "12-25 18:30", attendance.makeup_time_label(short: true)

    attendance.update!(makeup_at: nil)
    assert_equal "2026-12-25", attendance.makeup_time_label
  end

  test "rejects a remark longer than 500 characters" do
    attendance = Attendance.new(remark: "长" * 501)

    assert_not attendance.valid?
    assert attendance.errors[:remark].any?
  end

  test "status meta maps every status to a label, name and semantic color" do
    expected = {
      "normal" => [ "√", "正常", "success" ],
      "filled" => [ "补", "补课", "success" ],
      "absent" => [ "缺", "缺课", "error" ],
      "personal_leave" => [ "事", "事假", "warning" ],
      "sick_leave" => [ "病", "病假", "warning" ],
      "quit" => [ "退", "退课", "neutral" ],
      "transfer" => [ "转", "转出", "neutral" ],
      "transfer_in" => [ "入", "转入", "neutral" ]
    }

    expected.each do |status, (label, name, color)|
      attendance = Attendance.new(status: status)
      assert_equal label, attendance.status_label
      assert_equal name, attendance.status_name
      assert_equal color, attendance.badge_class
    end
  end

  test "status meta colors use only valid daisyUI v5 badge colors" do
    valid = %w[success error warning neutral ghost]
    Attendance::STATUS_META.each_value do |meta|
      assert_includes valid, meta[:color]
    end
  end

  test "unknown status falls back to safe display values" do
    attendance = Attendance.new
    attendance.status = nil
    assert_equal "—", attendance.status_label
    assert_equal "未录入", attendance.status_name
    assert_equal "ghost", attendance.badge_class
  end

  private
    def attendance_for(course)
      course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id)
    end
end
