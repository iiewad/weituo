require "test_helper"

class Admin::MakeupAttendancesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = semester_klasses(:sk_math_2)
    @host = semester_klasses(:sk_math_3)
    @student = students(:student_7_1)
    @source_ks = klass_students(:ks_2)
    @source_course = @source.courses.find_by!(seq: 1)
    @host_course = @host.courses.find_by!(seq: 1)
    @source_course.start!
    @host_course.start!
    @source_attendance = @source_course.attendances.find_by!(klass_student_id: @source_ks.id)
    @source_attendance.mark_absent!
  end

  test "create registers a makeup for the missed source lesson" do
    assert_difference -> { MakeupAttendance.count }, 1 do
      post admin_semester_klass_makeup_attendances_path(@host),
        params: { student_id: @student.id, course_id: @host_course.id }
    end

    assert_redirected_to admin_semester_klass_path(@host)
    assert_match "已登记", flash[:notice]
    assert_equal "absent", @source_attendance.reload.status
    assert_equal @source, MakeupAttendance.last.source_semester_klass
  end

  test "create rejects a source lesson that is still normal" do
    @source_attendance.mark_normal!

    assert_no_difference -> { MakeupAttendance.count } do
      post admin_semester_klass_makeup_attendances_path(@host),
        params: { student_id: @student.id, course_id: @host_course.id }
    end

    assert_match "不是缺课 / 事假 / 病假", flash[:alert]
  end

  test "create registers a makeup from a same-grade same-subject class in another genre" do
    source = SemesterKlass.create!(
      campuse: campuses(:campuse_1), semester: semesters(:semester_current),
      grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
      genre: "JY", phase: 1, seq: 10, times: 2
    )
    student = students(:student_7_2)
    klass_student = KlassStudent.create!(semester_klass: source, student: student, status: "in")
    source_course = source.courses.find_by!(seq: 1)
    source_course.start!
    source_course.attendances.find_by!(klass_student_id: klass_student.id).mark_absent!

    get admin_semester_klass_path(@host)

    assert_response :success
    assert_select "button[data-makeup-course-id='#{@host_course.id}']"
    assert_match "来自 #{source.name}", response.body

    assert_difference -> { MakeupAttendance.count }, 1 do
      post admin_semester_klass_makeup_attendances_path(@host),
        params: { student_id: student.id, course_id: @host_course.id }
    end

    assert_redirected_to admin_semester_klass_path(@host)
    assert_equal source, MakeupAttendance.last.source_semester_klass
  end

  test "create stores makeup time and remark" do
    post admin_semester_klass_makeup_attendances_path(@host),
      params: { student_id: @student.id, course_id: @host_course.id,
                makeup_date: "2026-12-25", time_slot_id: time_slots(:one).id, remark: " 家长临时调整时间 " }

    record = MakeupAttendance.last
    assert_equal "2026-12-25 08:00", record.makeup_at.strftime("%Y-%m-%d %H:%M")
    assert_equal "家长临时调整时间", record.remark
  end

  test "show renders the makeup time and remark on the marker" do
    MakeupAttendance.create!(
      semester_klass: @host, course: @host_course, student: @student,
      makeup_at: Time.zone.local(2026, 12, 25, 18, 30), remark: "家长临时调整时间"
    )

    get admin_semester_klass_path(@host)

    assert_response :success
    assert_select "span[title*='2026-12-25 18:30'][title*='备注：家长临时调整时间']", text: "补"
    assert_match "2026-12-25 18:30", response.body
    assert_match "备注：家长临时调整时间", response.body
  end

  test "source class external makeup includes time and remark" do
    MakeupAttendance.create!(
      semester_klass: @host, course: @host_course, student: @student,
      makeup_at: Time.zone.local(2026, 12, 25, 18, 30), remark: "家长临时调整时间"
    )

    get admin_semester_klass_path(@source)

    assert_response :success
    assert_select "#attendance_cell_#{@source_ks.id}_#{@source_course.id} button[title*='2026-12-25 18:30'][title*='备注：家长临时调整时间']", text: "外补"
  end

  test "create rejects a student outside the same class scope" do
    other = Student.create!(name: "跨班补课失败", campuse: campuses(:campuse_1), grade: grades(:grade_7))

    assert_no_difference -> { MakeupAttendance.count } do
      post admin_semester_klass_makeup_attendances_path(@host),
        params: { student_id: other.id, course_id: @host_course.id }
    end

    assert_match "补课登记失败", flash[:alert]
  end

  test "show renders the makeup student as an extra row" do
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    get admin_semester_klass_path(@host)

    assert_response :success
    assert_select "tr span[title=?]", "补课 · 来自 #{@source.name}"
    assert_select "tr", text: /补课 · 来自 #{Regexp.escape(@source.name)}/, count: 0
  end

  test "show offers the plus entry only on courses with eligible students" do
    get admin_semester_klass_path(@host)

    assert_response :success
    assert_select "button[data-makeup-course-id='#{@host_course.id}']"
  end

  test "source class shows an external makeup mark with a cancel action" do
    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    get admin_semester_klass_path(@source)

    assert_response :success
    cell = "#attendance_cell_#{@source_ks.id}_#{@source_course.id}"
    assert_select "#{cell} .badge", text: "外补"
    assert_select "#{cell} [data-attendance-card-target='trigger']"
    assert_select "#{cell} form", count: 0

    # 取消补课的按钮在按需加载的操作卡里
    get card_admin_semester_klass_course_attendance_path(@source, @source_course, @source_attendance)
    assert_response :success
    assert_select "form[action='#{admin_semester_klass_makeup_attendance_path(@host, record)}']"
    assert_select "form[action*='/mark']", count: 0
  end

  test "source class external makeup cell cannot be marked" do
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    put mark_admin_semester_klass_course_attendance_path(@source, @source_course, @source_attendance),
      params: { status: "normal" }

    assert_redirected_to admin_semester_klass_path(@source)
    assert_match "已在外班补课", flash[:alert]
    assert_equal "absent", @source_attendance.reload.status
  end

  test "source class cell becomes editable after the makeup record is removed" do
    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)
    record.destroy!

    put mark_admin_semester_klass_course_attendance_path(@source, @source_course, @source_attendance),
      params: { status: "normal" }

    assert_equal "normal", @source_attendance.reload.status
  end

  test "source class shows the external mark for a leave makeup" do
    @source_attendance.mark_sick_leave!
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    get admin_semester_klass_path(@source)

    assert_response :success
    assert_select ".badge", text: "外补"
  end

  test "source class export uses the external makeup label" do
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    get export_attendance_admin_semester_klass_path(@source)

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_match %r{<t[^>]*>外补</t>}, strings
  end

  test "destroy removes the makeup record" do
    record = MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    assert_difference -> { MakeupAttendance.count }, -1 do
      delete admin_semester_klass_makeup_attendance_path(@host, record)
    end

    assert_redirected_to admin_semester_klass_path(@host)
  end

  test "single class export includes the makeup row" do
    MakeupAttendance.create!(semester_klass: @host, course: @host_course, student: @student)

    get export_attendance_admin_semester_klass_path(@host)

    assert_response :success
    workbook = Zip::File.open_buffer(StringIO.new(response.body))
    strings = workbook.read("xl/sharedStrings.xml").force_encoding("UTF-8")
    assert_includes strings, "补课 · 来自 #{@source.name}"
  end
end
