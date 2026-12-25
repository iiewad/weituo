require "test_helper"

class Admin::AttendancesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  %w[absent personal_leave sick_leave quit].each do |status|
    test "mark #{status}" do
      attendance = prepared_attendance

      mark(attendance, status)

      assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
      assert_equal status, attendance.reload.status
    end
  end

  test "mark records the operator and timestamp" do
    attendance = prepared_attendance

    mark(attendance, "absent")

    assert_equal users(:one), attendance.reload.marked_by
    assert attendance.created_at.present?
    assert attendance.updated_at.present?
  end

  test "mark normal restores a mistaken absence" do
    attendance = prepared_attendance
    attendance.mark_absent!

    mark(attendance, "normal")

    assert_equal "normal", attendance.reload.status
  end

  test "mark quit survives an archived enrollment" do
    attendance = prepared_attendance
    klass_students(:ks_2).archive!

    mark(attendance, "quit")

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_equal "quit", attendance.reload.status
    assert klass_students(:ks_2).reload.archived_at.present?
  end

  test "mark rejects an unstarted course" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_2))

    mark(attendance, "absent")

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "尚未开课", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_nil attendance.reload.marked_by
  end

  test "transfer rejects an unstarted source course" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_2))
    target = semester_klasses(:sk_math_3)

    put transfer_admin_semester_klass_course_attendance_path(
      sk, course, attendance, target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "尚未开课", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
  end

  test "mark filled after an absence" do
    attendance = prepared_attendance
    attendance.mark_absent!

    mark(attendance, "filled")

    assert_equal "filled", attendance.reload.status
  end

  test "mark filled stores makeup time and remark" do
    attendance = prepared_attendance
    attendance.mark_absent!

    mark(attendance, "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: " 家长临时调整时间 ")

    assert_equal "filled", attendance.reload.status
    assert_equal "2026-12-25 08:00", attendance.makeup_at.strftime("%Y-%m-%d %H:%M")
    assert_equal "家长临时调整时间", attendance.remark
  end

  test "mark filled streams makeup time and remark on the cell" do
    attendance = prepared_attendance
    attendance.mark_absent!

    put mark_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance
    ), params: { status: "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: "家长临时调整时间" }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, "12-25 08:00"
    assert_includes response.body, "备注：家长临时调整时间"
    assert_select "button[title*='2026-12-25 08:00'][title*='备注：家长临时调整时间']", text: "补"
  end

  test "mark changing away from filled clears makeup time and remark" do
    attendance = prepared_attendance
    attendance.mark_absent!
    mark(attendance, "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: "家长临时调整时间")

    mark(attendance, "normal")

    assert_equal "normal", attendance.reload.status
    assert_nil attendance.makeup_at
    assert_nil attendance.remark
  end

  test "mark filled can update makeup time and remark on an already filled attendance" do
    attendance = prepared_attendance
    attendance.mark_absent!
    mark(attendance, "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: "原备注")
    sk = attendance.course.semester_klass

    put mark_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance),
      params: { status: "filled", makeup_date: "2026-12-26", time_slot_id: time_slots(:two).id, remark: " 新备注 " }, as: :turbo_stream

    assert_response :success
    assert_equal "filled", attendance.reload.status
    assert_equal "2026-12-26 10:00", attendance.makeup_at.strftime("%Y-%m-%d %H:%M")
    assert_equal "新备注", attendance.remark
    assert_includes response.body, "12-26 10:00"
    assert_includes response.body, "备注：新备注"
  end

  test "filled attendance card offers editing makeup info with current values" do
    attendance = prepared_attendance
    attendance.mark_absent!
    mark(attendance, "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: "原备注")
    sk = attendance.course.semester_klass

    get card_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance)

    assert_response :success
    assert_select "button[data-action='attendance-card#openMakeupFilled'][data-makeup-filled-title='修改补课信息'][data-makeup-filled-date='2026-12-25'][data-makeup-filled-time-slot-id='#{time_slots(:one).id}'][data-makeup-filled-remark='原备注']", text: "修改补课信息"
  end

  test "attendance card for filled shows registered makeup time and remark" do
    attendance = prepared_attendance
    attendance.mark_absent!
    mark(attendance, "filled", makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: "家长临时调整时间")

    get card_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance
    )

    assert_response :success
    assert_select "p", text: /补课日期时间：2026-12-25 08:00/
    assert_select "p", text: /备注：家长临时调整时间/
  end

  test "absent attendance card opens the makeup filled modal instead of submitting directly" do
    attendance = prepared_attendance
    attendance.mark_absent!
    sk = attendance.course.semester_klass

    get card_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance)

    assert_response :success
    assert_select "button[data-action='attendance-card#openMakeupFilled'][data-makeup-filled-url='#{mark_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance, status: "filled")}']", text: "补课销假"
    assert_select "form[action='#{mark_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance, status: "filled")}']", count: 0
  end

  test "show renders makeup filled registration modal" do
    sk = semester_klasses(:sk_math_2)

    get admin_semester_klass_path(sk)

    assert_response :success
    assert_select "#makeup-filled-modal input[type='date'][data-attendance-card-target='makeupFilledDate']"
    assert_select "#makeup-filled-modal select[name='time_slot_id'][data-attendance-card-target='makeupFilledTimeSlot'] option[value='#{time_slots(:one).id}']", text: "08:00-09:30"
    assert_select "#makeup-filled-modal input[name='remark'][data-attendance-card-target='makeupFilledRemark']"
    assert_select "#makeup-filled-modal input[type='submit'][value='确认补课销假']"
  end

  test "mark streams a row replacement for a plain status" do
    attendance = prepared_attendance
    ks = klass_students(:ks_2)

    put mark_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance
    ), params: { status: "absent" }, as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action='replace'][target='attendance_cell_#{ks.id}_#{attendance.course_id}']"
    assert_select "turbo-stream[action='update'][target='flash']"
    assert_includes response.body, "id=\"attendance_cell_#{ks.id}_#{attendance.course_id}\""
    assert_equal "absent", attendance.reload.status
    assert_equal users(:one), attendance.marked_by
  end

  test "mark streams a second status change on the same row" do
    attendance = prepared_attendance
    attendance.mark_absent!
    ks = klass_students(:ks_2)

    put mark_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance
    ), params: { status: "filled" }, as: :turbo_stream

    assert_response :success
    assert_select "turbo-stream[action='replace'][target='attendance_cell_#{ks.id}_#{attendance.course_id}']"
    assert_equal "filled", attendance.reload.status
  end

  test "mark refuses removed statuses" do
    attendance = prepared_attendance

    %w[transfer_in transfer_out rejoin].each do |status|
      put mark_admin_semester_klass_course_attendance_path(
        attendance.course.semester_klass, attendance.course, attendance
      ), params: { status: status }, as: :turbo_stream

      assert_response :redirect
      assert_match "未知的考勤状态", flash[:alert]
    end
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
    assert_nil klass_students(:ks_2).transfer_in_seq
    assert_nil attendance.marked_by
  end

  test "mark refuses to restore a real transfer" do
    attendance = prepared_attendance
    attendance.mark_transfer!

    mark(attendance, "normal")

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "无法改为「正常」", flash[:alert]
    assert_equal "transfer", attendance.reload.status
  end

  test "mark refuses to change an auto-generated transfer_in" do
    attendance = prepared_attendance
    klass_students(:ks_2).update!(transfer_source_klass: semester_klasses(:sk_math_3), transfer_in_seq: 2)
    attendance.update!(status: "transfer_in")

    mark(attendance, "normal")

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "无法改为「正常」", flash[:alert]
    assert_equal "transfer_in", attendance.reload.status
  end

  test "attendance card never offers manual transfer markers, even after the class ends" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 1)
    course.start!
    sk.courses.where(start_date: nil).update_all(start_date: Date.current)
    attendance = course.attendances.find_by!(klass_student: klass_students(:ks_2))

    # 操作卡按需加载：直接请求格子接口
    get card_admin_semester_klass_course_attendance_path(sk, course, attendance)

    assert_response :success
    assert_select "form[action='#{mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "transfer_in")}']", count: 0
    assert_select "form[action='#{mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "transfer_out")}']", count: 0
    assert_select "form button", text: "标记为转入", count: 0
    assert_select "form button", text: "标记为转出", count: 0
    # 常规状态操作不受影响
    assert_select "form[action='#{mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")}']", text: "缺课"
  end

  test "mark streams quit as a redirect so rosters and badges refresh" do
    attendance = prepared_attendance
    sk = attendance.course.semester_klass

    put mark_admin_semester_klass_course_attendance_path(sk, attendance.course, attendance),
      params: { status: "quit" }, as: :turbo_stream

    assert_response :redirect
    assert_redirected_to admin_semester_klass_path(sk)
    assert_equal "quit", attendance.reload.status
  end

  test "mark rejects an unstarted course for stream requests" do
    sk = semester_klasses(:sk_math_2)
    course = sk.courses.find_by!(seq: 2)
    attendance = course.attendances.create!(klass_student: klass_students(:ks_2))

    put mark_admin_semester_klass_course_attendance_path(sk, course, attendance),
      params: { status: "absent" }, as: :turbo_stream

    assert_response :redirect
    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "尚未开课", flash[:alert]
    assert_equal "normal", attendance.reload.status
  end

  test "mark quit cascades to later started courses and the enrollment" do
    attendance = prepared_attendance
    later = semester_klasses(:sk_math_2).courses.find_by!(seq: 2)
    later.start!

    mark(attendance, "quit")

    assert_equal "out", klass_students(:ks_2).reload.status
    assert_equal "quit", later.attendances.find_by!(klass_student_id: klass_students(:ks_2).id).status
    assert_nil semester_klasses(:sk_math_2).courses.find_by!(seq: 3)
      .attendances.find_by(klass_student_id: klass_students(:ks_2).id)
  end

  test "rejects backfilling attendance for a historical semester's class" do
    sk = semester_klasses(:sk_math_1)
    course = sk.courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by!(klass_student_id: klass_students(:ks_1).id)

    put mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")

    assert_redirected_to admin_semester_klass_path(sk)
    assert_match "已锁定只读", flash[:alert]
    assert_not_equal "absent", attendance.reload.status
  end

  test "cannot mark attendance from another campus" do
    other_campuse = Campuse.create!(name: "其他校区", school: schools(:school_1))
    other_semester = other_campuse.semesters.create!(name: "其他学期", seq: 1)
    sk = SemesterKlass.create!(
      campuse: other_campuse, semester: other_semester,
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 9, times: 1
    )
    ks = KlassStudent.create!(semester_klass: sk, student: students(:student_7_1), status: "in")
    course = sk.courses.find_by!(seq: 1)
    course.start!
    attendance = course.attendances.find_by!(klass_student: ks)

    put mark_admin_semester_klass_course_attendance_path(sk, course, attendance, status: "absent")

    assert_response :not_found
    assert_equal "normal", attendance.reload.status
  end

  test "mark rejects an unknown status" do
    attendance = prepared_attendance

    assert_no_changes -> { attendance.reload.status } do
      mark(attendance, "bogus")
    end

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_equal "未知的考勤状态", flash[:alert]
    assert_nil attendance.reload.marked_by
  end

  test "mark rejects a bare transfer without a target class" do
    attendance = prepared_attendance

    mark(attendance, "transfer")

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "转出请在转出抽屉中选择目标班级", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_nil attendance.reload.marked_by
    assert_equal "in", klass_students(:ks_2).reload.status
  end

  test "mark reports an invalid transition instead of raising" do
    attendance = prepared_attendance

    mark(attendance, "filled")

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "无法改为「补课」", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_nil attendance.reload.marked_by
  end

  test "transfer marks the source lesson as transfer and enrolls the student in the target class" do
    attendance = prepared_attendance
    target = semester_klasses(:sk_math_3)

    put transfer_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance,
      target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    # 源班转出课次本身记为「转出」，被覆盖的真实考勤留在快照里供反向转回恢复
    assert_equal "transfer", attendance.reload.status
    assert_equal target.id, attendance.transfer_target_klass_id
    assert_equal "transfer", klass_students(:ks_2).reload.status
    assert target.klass_students.exists?(student_id: students(:student_7_1).id)
  end

  test "transfer aligns the entry course and marks earlier started target courses as transfer_in" do
    source = semester_klasses(:sk_math_2)
    source.courses.order(:seq).limit(3).each(&:start!)
    ks = klass_students(:ks_2)
    source.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: ks.id).mark_personal_leave!
    source.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: ks.id).mark_absent!
    transfer_attendance = source.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: ks.id)

    target = semester_klasses(:sk_math_3)
    target.courses.order(:seq).limit(2).each(&:start!)

    put transfer_admin_semester_klass_course_attendance_path(
      source, source.courses.find_by!(seq: 3), transfer_attendance,
      target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(source)
    target_ks = target.klass_students.find_by!(student_id: ks.student_id)
    # 目标班入班课次之前已开课次统一标记「转入」，不再沿用源班考勤
    assert_equal "transfer_in", target.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: target_ks.id).status
    assert_equal "transfer_in", target.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: target_ks.id).status
    assert_nil target.courses.find_by!(seq: 3).attendances.find_by(klass_student_id: target_ks.id)
    # 源班真实考勤原样保留：转出课次之前的课次不变，转出课次本身记为「转出」
    assert_equal "personal_leave", source.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: ks.id).status
    assert_equal "absent", source.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: ks.id).status
    assert_equal "transfer", transfer_attendance.reload.status
    # 转入来源与入班课次记录在目标班报名上：入班课次按源班转出课次（第 3 课）同序号对齐为第 3 课
    assert_equal source, target_ks.reload.transfer_source_klass
    assert_equal 3, target_ks.transfer_in_seq

    # 入班前的课次后补开课时标记「转入」，入班课次起正常出勤
    target.courses.find_by!(seq: 3).start!
    assert_equal "normal", target.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: target_ks.id).status
    target.courses.find_by!(seq: 4).start!
    assert_equal "normal", target.courses.find_by!(seq: 4).attendances.find_by!(klass_student_id: target_ks.id).status
  end

  test "transferring out on lesson 4 shows transfer in the source and transfer_in only before lesson 4 in the target" do
    source = semester_klasses(:sk_math_2)
    source.courses.order(:seq).limit(5).each(&:start!)
    ks = klass_students(:ks_2)
    source_row_4 = source.courses.find_by!(seq: 4).attendances.find_by!(klass_student_id: ks.id)
    target = semester_klasses(:sk_math_3)
    target.courses.order(:seq).limit(5).each(&:start!)

    transfer_to(source_row_4, target)

    # 源班第 4 课本身记为「转出」
    assert_equal "transfer", source_row_4.reload.status
    # 目标班入班课次同序号对齐为第 4 课：第 1-3 课「转入」，第 4 课起正常
    target_ks = target.klass_students.find_by!(student_id: ks.student_id)
    assert_equal 4, target_ks.transfer_in_seq
    (1..3).each do |seq|
      row = target.courses.find_by!(seq: seq).attendances.find_by!(klass_student_id: target_ks.id)
      assert_equal "transfer_in", row.status, "目标班第 #{seq} 课应为转入"
    end
    (4..5).each do |seq|
      row = target.courses.find_by!(seq: seq).attendances.find_by!(klass_student_id: target_ks.id)
      assert_equal "normal", row.status, "目标班第 #{seq} 课应正常出勤"
    end
  end

  test "transfer into a fresh class marks later-started courses before the entry as transfer_in" do
    source = semester_klasses(:sk_math_2)
    source.courses.order(:seq).limit(3).each(&:start!)
    ks = klass_students(:ks_2)
    transfer_attendance = source.courses.find_by!(seq: 3).attendances.find_by!(klass_student_id: ks.id)
    target = semester_klasses(:sk_math_3)

    # 先转入全新目标班（入班课次按源班转出课次同序号对齐为第 3 课），再批量补开第 1-5 课
    transfer_to(transfer_attendance, target)
    target_ks = target.klass_students.find_by!(student_id: ks.student_id)
    assert_equal 3, target_ks.transfer_in_seq

    target.courses.order(:seq).limit(5).each(&:start!)
    (1..2).each do |seq|
      row = target.courses.find_by!(seq: seq).attendances.find_by!(klass_student_id: target_ks.id)
      assert_equal "transfer_in", row.status, "第 #{seq} 课应为转入"
    end
    (3..5).each do |seq|
      row = target.courses.find_by!(seq: seq).attendances.find_by!(klass_student_id: target_ks.id)
      assert_equal "normal", row.status, "第 #{seq} 课应正常出勤"
    end
  end

  test "transfer into a finished class is allowed and aligns the entry course" do
    attendance = prepared_attendance
    target = semester_klasses(:sk_math_3)
    target.courses.update_all(start_date: Date.current)

    put transfer_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance,
      target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_equal "transfer", attendance.reload.status
    assert_equal "transfer", klass_students(:ks_2).reload.status
    target_ks = target.klass_students.find_by!(student_id: students(:student_7_1).id)
    assert_equal target.id, attendance.transfer_target_klass_id
    # 源班第 1 课转出，目标班也从第 1 课起算，第 1 课起正常出勤
    assert_equal 1, target_ks.transfer_in_seq
    assert_equal "normal", target.courses.find_by!(seq: 1).attendances.find_by!(klass_student_id: target_ks.id).status
    assert_equal "normal", target.courses.find_by!(seq: 2).attendances.find_by!(klass_student_id: target_ks.id).status
  end

  test "transfer rejects a target class without courses" do
    attendance = prepared_attendance
    target = semester_klasses(:sk_math_3)
    target.courses.destroy_all

    put transfer_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance,
      target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "没有课次", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
  end

  test "transfer requires an available target class" do
    attendance = prepared_attendance

    put transfer_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance
    )

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
  end

  test "transfer rejects a class that already contains the student" do
    attendance = prepared_attendance
    target = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 88, times: 1
    )
    KlassStudent.create!(semester_klass: target, student: students(:student_7_1), status: "in")

    put transfer_admin_semester_klass_course_attendance_path(
      attendance.course.semester_klass, attendance.course, attendance,
      target_semester_klass_id: target.id
    )

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
  end

  test "transfer can move a student back to the class they left" do
    class_a = semester_klasses(:sk_math_2)
    class_b = semester_klasses(:sk_math_3)
    ks = klass_students(:ks_2)

    a_first = class_a.courses.find_by!(seq: 1)
    a_first.start!
    a_transfer_row = a_first.attendances.find_by!(klass_student_id: ks.id)
    transfer_to(a_transfer_row, class_b)
    assert_equal "transfer", ks.reload.status

    b_first = class_b.courses.find_by!(seq: 1)
    b_second = class_b.courses.find_by!(seq: 2)
    [ b_first, b_second ].each(&:start!)
    b_ks = class_b.klass_students.find_by!(student_id: ks.student_id)
    b_transfer_row = b_second.attendances.find_by!(klass_student_id: b_ks.id)

    transfer_to(b_transfer_row, class_a)

    assert_redirected_to admin_semester_klass_path(class_b)
    assert_equal "in", ks.reload.status
    # 原班 A 第 1 课曾转出，转回时按快照恢复为真实考勤
    assert_equal "normal", a_transfer_row.reload.status
    assert_equal "transfer", b_ks.reload.status
    # B 班第 2 课是转出点，本身记为「转出」，快照保留真实出勤供再次转回
    assert_equal "transfer", b_transfer_row.reload.status
    assert_equal "normal", b_transfer_row.status_before_transfer
    assert_equal class_a.id, b_transfer_row.transfer_target_klass_id
  end

  test "a student can be transferred back and forth repeatedly" do
    class_a = semester_klasses(:sk_math_2)
    class_b = semester_klasses(:sk_math_3)
    ks = klass_students(:ks_2)

    a_first = class_a.courses.find_by!(seq: 1)
    a_first.start!
    transfer_to(a_first.attendances.find_by!(klass_student_id: ks.id), class_b)

    # B 班入班课次与源班转出课次同序号对齐为第 1 课：第 1 课起正常出勤
    b_first = class_b.courses.find_by!(seq: 1)
    b_second = class_b.courses.find_by!(seq: 2)
    [ b_first, b_second ].each(&:start!)
    b_ks = class_b.klass_students.find_by!(student_id: ks.student_id)
    assert_equal 1, b_ks.transfer_in_seq
    assert_equal "normal", b_first.attendances.find_by!(klass_student_id: b_ks.id).status
    transfer_to(b_second.attendances.find_by!(klass_student_id: b_ks.id), class_a)
    assert_equal "in", ks.reload.status

    # 回到 A 班入班课次对齐为第 2 课：A 第 1 课是转出点，按快照恢复为正常出勤
    a_second = class_a.courses.find_by!(seq: 2)
    a_third = class_a.courses.find_by!(seq: 3)
    [ a_second, a_third ].each(&:start!)
    assert_equal "normal", a_first.attendances.find_by!(klass_student_id: ks.id).status
    assert_equal "normal", a_second.attendances.find_by!(klass_student_id: ks.id).status
    transfer_to(a_third.attendances.find_by!(klass_student_id: ks.id), class_b)

    assert_equal "transfer", ks.reload.status
    assert_equal "in", b_ks.reload.status
  end

  test "transferring back keeps the original class's real attendance statuses" do
    class_a = semester_klasses(:sk_math_2)
    class_b = semester_klasses(:sk_math_3)
    ks = klass_students(:ks_2)

    a_first = class_a.courses.find_by!(seq: 1)
    a_second = class_a.courses.find_by!(seq: 2)
    [ a_first, a_second ].each(&:start!)
    a_first_row = a_first.attendances.find_by!(klass_student_id: ks.id)
    a_first_row.mark_sick_leave!
    a_second_row = a_second.attendances.find_by!(klass_student_id: ks.id)

    transfer_to(a_second_row, class_b)
    # 转出点本身记为「转出」，真实状态留在快照
    assert_equal "transfer", a_second_row.reload.status
    assert_equal "normal", a_second_row.status_before_transfer
    assert_equal "sick_leave", a_first_row.reload.status

    b_first = class_b.courses.find_by!(seq: 1)
    b_second = class_b.courses.find_by!(seq: 2)
    b_third = class_b.courses.find_by!(seq: 3)
    [ b_first, b_second, b_third ].each(&:start!)
    b_ks = class_b.klass_students.find_by!(student_id: ks.student_id)
    # B 班入班课次对齐为第 2 课：第 1 课标记「转入」，第 2 课起正常出勤
    assert_equal "transfer_in", b_first.attendances.find_by!(klass_student_id: b_ks.id).status
    assert_equal "normal", b_second.attendances.find_by!(klass_student_id: b_ks.id).status
    b_third.attendances.find_by!(klass_student_id: b_ks.id).mark_absent!

    # 从 B 第 3 课转回 A：入班课次对齐为第 3 课，A 第 1、2 课是入班前已开课次
    transfer_to(b_third.attendances.find_by!(klass_student_id: b_ks.id), class_a)

    # A 第 1 课的真实考勤（病假）原样保留，A 第 2 课按转出前的快照恢复为正常
    assert_equal "sick_leave", a_first_row.reload.status
    assert_equal "normal", a_second_row.reload.status
    assert_equal "in", ks.reload.status
    assert_equal class_b, ks.reload.transfer_source_klass
    assert_equal 3, ks.transfer_in_seq
  end

  test "transfer rejects a class where the student already quit" do
    attendance = prepared_attendance
    target = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 89, times: 1
    )
    KlassStudent.create!(semester_klass: target, student: students(:student_7_1), status: "out")

    transfer_to(attendance, target)

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "曾在", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
    assert_equal "out", target.klass_students.find_by!(student_id: students(:student_7_1).id).status
  end

  test "transfer refreshes the student's grade director on the student list" do
    tg = create_grade_director("TG主任", "TG")
    jy = create_grade_director("JY主任", "JY")
    xq = create_grade_director("XQ主任", "XQ")
    source = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 97, times: 1
    )
    target = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "XQ", seq: 98, times: 1
    )
    klass_student = KlassStudent.create!(
      semester_klass: source, student: students(:student_7_1), status: "in"
    )
    course = source.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student:, status: "normal")

    get admin_students_path
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{jy.name}/

    transfer_to(attendance, target)

    get admin_students_path
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{xq.name}/
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{tg.name}/, count: 0
  end

  test "quit refreshes the student's grade director on the student list" do
    tg = create_grade_director("TG主任", "TG")
    jy = create_grade_director("JY主任", "JY")
    klass = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", seq: 96, times: 1
    )
    klass_student = KlassStudent.create!(
      semester_klass: klass, student: students(:student_7_1), status: "in"
    )
    course = klass.courses.find_by!(seq: 1)
    course.update!(start_date: Date.current)
    attendance = course.attendances.create!(klass_student:, status: "normal")

    get admin_students_path
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{jy.name}/

    mark(attendance, "quit")

    get admin_students_path
    assert_select "tr#student-row-#{students(:student_7_1).id}", text: /#{tg.name}/
  end

  test "transfer rejects a target class that conflicts with another enrolled class" do
    attendance = prepared_attendance
    target = semester_klasses(:sk_math_3)
    target.update!(time_slot: time_slots(:one))
    blocking = SemesterKlass.create!(
      semester: semesters(:semester_current), campuse: campuses(:campuse_1),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "TG", seq: 66, times: 1, time_slot: time_slots(:one)
    )
    student = students(:student_7_1)
    KlassStudent.create!(semester_klass: blocking, student: student, status: "in")

    transfer_to(attendance, target)

    assert_redirected_to admin_semester_klass_path(attendance.course.semester_klass)
    assert_match "与 #{blocking.name} 的上课时段冲突，无法转入", flash[:alert]
    assert_equal "normal", attendance.reload.status
    assert_equal "in", klass_students(:ks_2).reload.status
    assert_not target.klass_students.exists?(student_id: student.id)
  end

  private
    def create_grade_director(name, genre)
      user = User.create!(name:, password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ genre ]
      )
      user
    end

    def transfer_to(attendance, target)
      put transfer_admin_semester_klass_course_attendance_path(
        attendance.course.semester_klass, attendance.course, attendance,
        target_semester_klass_id: target.id
      )
    end

    def prepared_attendance
      course = semester_klasses(:sk_math_2).courses.find_by!(seq: 1)
      course.start!
      course.attendances.find_by!(klass_student_id: klass_students(:ks_2).id)
    end

    def mark(attendance, status, **extra)
      put mark_admin_semester_klass_course_attendance_path(
        attendance.course.semester_klass, attendance.course, attendance, status: status
      ), params: { status: status, **extra }
    end
end
