require "test_helper"

class McpOperationsTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @campuse = campuses(:campuse_1)
    @token, @raw = McpToken.issue!(user: @user, campuse: @campuse, name: "运营集成测试")
  end

  test "referral overview and records use the same scope as the dashboard" do
    existing_count = StudentReferral.count
    StudentReferral.create!(referrer: students(:student_7_1), referred: students(:student_7_5))

    overview = tool_payload(rpc("tools/call", params: { name: "get_referral_overview", arguments: {} }))
    assert_equal existing_count + 1, overview.dig("data", "summary", "referral_count")
    assert_equal 21, overview.dig("data", "top_referrers", 0, "student_id")

    records = tool_payload(rpc("tools/call", params: { name: "get_referral_records", arguments: {} }))
    assert_equal existing_count + 1, records.dig("data", "records").size
    assert records.dig("data", "records").any? { |row| row.dig("referred", "student_id") == students(:student_7_5).id }
  end

  test "search_students returns status and omits contact fields" do
    body = tool_payload(rpc("tools/call", params: {
      name: "search_students",
      arguments: { name: "7_学生1" }
    }))

    row = body.dig("data", "students").find { |student| student["student_id"] == students(:student_7_1).id }
    assert row
    assert_equal "in_class", row["status"]
    assert_not row.key?("phone")
    assert_not row.key?("guardians")
  end

  test "student profile and attendance summarize the student" do
    profile = tool_payload(rpc("tools/call", params: {
      name: "get_student_profile", arguments: { student_id: students(:student_7_1).id }
    }))

    assert_equal students(:student_7_1).identity_label, profile.dig("data", "student", "name")
    assert profile.dig("data", "current_classes").any? { |row| row["semester_klass_id"] == semester_klasses(:sk_math_2).id }
    assert_not profile.dig("data", "student").key?("phone")

    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    Attendance.create!(course:, klass_student: klass_students(:ks_2), status: "normal")

    attendance = tool_payload(rpc("tools/call", params: {
      name: "get_student_attendance", arguments: { student_id: students(:student_7_1).id }
    }))
    assert_equal 1, attendance.dig("data", "summary", "counts", "normal")
    assert_equal "normal", attendance.dig("data", "classes", 0, "counts").keys.first
  end

  test "class list, detail and teacher workload reflect the current semester" do
    list = tool_payload(rpc("tools/call", params: { name: "list_classes", arguments: {} }))
    row = list.dig("data", "rows").find { |item| item["semester_klass_id"] == semester_klasses(:sk_math_2).id }
    assert row
    assert_equal 1, row["active_count"]
    assert_equal 16, row["course_total"]

    detail = tool_payload(rpc("tools/call", params: {
      name: "get_class_detail", arguments: { semester_klass_id: semester_klasses(:sk_math_2).id }
    }))
    assert_equal 16, detail.dig("data", "courses").size
    assert detail.dig("data", "roster").any? { |item| item["student_id"] == students(:student_7_1).id }
    assert_equal 1, detail.dig("data", "counts", "active")

    workload = tool_payload(rpc("tools/call", params: { name: "get_teacher_workload", arguments: {} }))
    teacher_row = workload.dig("data", "rows").find { |item| item["teacher_id"] == teachers(:math_teacher_1).id }
    assert teacher_row
    assert_operator teacher_row["class_count"], :>=, 2
    assert_equal 1, teacher_row["active_student_count"]
  end

  test "attendance summary and absentees expose class-level status" do
    klass = semester_klasses(:sk_math_2)
    students(:student_7_2).join_klass(klass)
    ks = KlassStudent.find_by!(student_id: students(:student_7_2).id, semester_klass_id: klass.id)

    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    Attendance.create!(course:, klass_student: klass_students(:ks_2), status: "normal")

    absent_course = courses(:sk_2_course_2)
    absent_course.update!(start_date: Date.current)
    Attendance.create!(course: absent_course, klass_student: ks, status: "absent")

    summary = tool_payload(rpc("tools/call", params: {
      name: "get_attendance_summary", arguments: { semester_klass_id: klass.id }
    }))
    assert_equal 2, summary.dig("data", "total")
    assert_equal 1, summary.dig("data", "counts", "absent")

    absentees = tool_payload(rpc("tools/call", params: {
      name: "get_absentees", arguments: { semester_klass_id: klass.id }
    }))
    assert_equal 1, absentees.dig("data", "summary", "total")
    assert_equal "缺课", absentees.dig("data", "rows", 0, "status_label")
  end

  test "makeup summary lists cross-class makeup records" do
    source_klass = semester_klasses(:sk_math_2)
    target_klass = semester_klasses(:sk_math_3)
    students(:student_7_2).join_klass(source_klass)
    ks = KlassStudent.find_by!(student_id: students(:student_7_2).id, semester_klass_id: source_klass.id)

    source_course = courses(:sk_2_course_1)
    source_course.update!(start_date: Date.current)
    Attendance.create!(course: source_course, klass_student: ks, status: "absent")

    target_course = courses(:sk_3_course_1)
    target_course.update!(start_date: Date.current)
    MakeupAttendance.create!(
      semester_klass: target_klass, course: target_course,
      student: students(:student_7_2), source_course:
    )

    body = tool_payload(rpc("tools/call", params: {
      name: "get_makeup_summary", arguments: { semester_klass_id: target_klass.id }
    }))
    assert_equal 1, body.dig("data", "summary", "total")
    assert_equal source_klass.name, body.dig("data", "rows", 0, "source_klass")
  end

  test "reservation details and exclusion list expose the current semester" do
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG",
      source_semester: semesters(:semester_current)
    )
    StudentExclusion.create!(
      campuse: @campuse, semester: semesters(:semester_current), student: students(:student_7_1),
      status: "approved", reason: "特殊学员",
      requested_by: @user, reviewed_by: @user, reviewed_at: Time.current
    )

    reservations = tool_payload(rpc("tools/call", params: {
      name: "get_reservation_details", arguments: { semester_id: semesters(:semester_current).id }
    }))
    assert_equal 1, reservations.dig("data", "summary", "total")
    assert_equal "pending", reservations.dig("data", "rows", 0, "status")
    assert_equal false, reservations.dig("data", "rows", 0, "paid")
    assert_equal "unpaid", reservations.dig("data", "rows", 0, "payment_status")

    exclusions = tool_payload(rpc("tools/call", params: {
      name: "list_student_exclusions", arguments: {}
    }))
    assert_equal "approved", exclusions.dig("data", "rows", 0, "status")
    assert_equal students(:student_7_1).id, exclusions.dig("data", "rows", 0, "student_id")
  end

  test "class attendance exposes the per-course matrix and makeup rows" do
    klass = semester_klasses(:sk_math_2)
    student = students(:student_7_1)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    Attendance.create!(course:, klass_student: klass_students(:ks_2), status: "absent")

    body = tool_payload(rpc("tools/call", params: {
      name: "get_class_attendance", arguments: { semester_klass_id: klass.id }
    }))
    row = body.dig("data", "students").find { |item| item["student_id"] == student.id }
    assert row
    cell = row["statuses"].find { |item| item["course_id"] == course.id }
    assert_equal "absent", cell["status"]
    assert_equal "缺课", cell["status_label"]
    assert_equal 1, body.dig("data", "summary", "counts", "absent")
    assert_equal 1, body.dig("data", "courses").find { |item| item["course_id"] == course.id }["counts"]["absent"]
  end

  test "class attendance lists cross-class makeup records" do
    source_klass = semester_klasses(:sk_math_2)
    target_klass = semester_klasses(:sk_math_3)
    students(:student_7_2).join_klass(source_klass)
    ks = KlassStudent.find_by!(student_id: students(:student_7_2).id, semester_klass_id: source_klass.id)

    source_course = courses(:sk_2_course_1)
    source_course.update!(start_date: Date.current)
    Attendance.create!(course: source_course, klass_student: ks, status: "absent")

    target_course = courses(:sk_3_course_1)
    target_course.update!(start_date: Date.current)
    MakeupAttendance.create!(
      semester_klass: target_klass, course: target_course,
      student: students(:student_7_2), source_course:
    )

    body = tool_payload(rpc("tools/call", params: {
      name: "get_class_attendance", arguments: { semester_klass_id: target_klass.id }
    }))
    assert_equal 1, body.dig("data", "makeup_attendances").size
    assert_equal source_klass.name, body.dig("data", "makeup_attendances", 0, "source_klass")
  end

  test "student schedule lists courses with status and makeup records" do
    student = students(:student_7_1)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    Attendance.create!(course:, klass_student: klass_students(:ks_2), status: "normal")

    body = tool_payload(rpc("tools/call", params: {
      name: "get_student_schedule", arguments: { student_id: student.id }
    }))
    assert_equal 16, body.dig("data", "rows").size
    row = body.dig("data", "rows").find { |item| item["course_id"] == course.id }
    assert_equal "normal", row["status"]
    assert_equal 1, body.dig("data", "summary", "counts", "normal")
  end

  test "course list and course attendance expose dates and statuses" do
    klass = semester_klasses(:sk_math_2)
    course = courses(:sk_2_course_1)
    course.update!(start_date: Date.current)
    Attendance.create!(course:, klass_student: klass_students(:ks_2), status: "normal")

    list = tool_payload(rpc("tools/call", params: {
      name: "list_courses", arguments: { semester_klass_id: klass.id }
    }))
    assert_equal 16, list.dig("data", "course_count")
    list_row = list.dig("data", "rows").find { |item| item["course_id"] == course.id }
    assert_equal Date.current.iso8601, list_row["date"]
    assert_equal 1, list_row.dig("attendance", "counts", "normal")

    detail = tool_payload(rpc("tools/call", params: {
      name: "get_course_attendance", arguments: { course_id: course.id }
    }))
    assert_equal 1, detail.dig("data", "summary", "counts", "normal")
    detail_row = detail.dig("data", "rows").find { |item| item["student_id"] == students(:student_7_1).id }
    assert_equal "normal", detail_row["status"]
    assert_equal "正常", detail_row["status_label"]
  end

  test "attendance detail filters by status and summarizes" do
    klass = semester_klasses(:sk_math_2)
    absent_course = courses(:sk_2_course_2)
    absent_course.update!(start_date: Date.current)
    Attendance.create!(course: absent_course, klass_student: klass_students(:ks_2), status: "absent")

    body = tool_payload(rpc("tools/call", params: {
      name: "list_attendances", arguments: { semester_klass_id: klass.id, status: "absent" }
    }))
    assert_equal 1, body.dig("data", "summary", "total")
    assert_equal 1, body.dig("data", "rows").size
    assert_equal "缺课", body.dig("data", "rows", 0, "status_label")
    assert_equal students(:student_7_1).id, body.dig("data", "rows", 0, "student_id")
  end

  test "school configuration tools expose semesters, grade subjects, day schools and users" do
    semesters_body = tool_payload(rpc("tools/call", params: { name: "list_semesters", arguments: {} }))
    assert_equal 3, semesters_body.dig("data", "semesters").size
    assert_equal semesters(:semester_current).id, semesters_body.dig("data", "current_semester_id")

    configs = tool_payload(rpc("tools/call", params: {
      name: "list_grade_subjects", arguments: { semester_id: semesters(:semester_current).id }
    }))
    assert_equal 2, configs.dig("data", "rows").size
    assert_equal 16, configs.dig("data", "rows").find { |row| row["grade_id"] == grades(:grade_7).id }["times"]

    schools = tool_payload(rpc("tools/call", params: { name: "list_day_schools", arguments: {} }))
    assert_equal 30, schools.dig("data", "rows", 0, "student_count")

    users = tool_payload(rpc("tools/call", params: { name: "list_campus_users", arguments: {} }))
    assert_equal 2, users.dig("data", "rows").size
    admin_row = users.dig("data", "rows").find { |row| row["user_id"] == users(:one).id }
    assert_equal "超级管理员", admin_row["role_label"]
    assert_not admin_row.key?("password_digest")
  end

  test "teacher list and detail reflect current semester workload" do
    list = tool_payload(rpc("tools/call", params: { name: "list_teachers", arguments: {} }))
    assert_equal 5, list.dig("data", "teacher_count")
    row = list.dig("data", "rows").find { |item| item["teacher_id"] == teachers(:math_teacher_1).id }
    assert_equal 2, row["class_count"]
    assert_equal 1, row["active_student_count"]

    detail = tool_payload(rpc("tools/call", params: {
      name: "get_teacher_detail", arguments: { teacher_id: teachers(:math_teacher_1).id }
    }))
    assert_equal 2, detail.dig("data", "summary", "class_count")
    assert_equal 32, detail.dig("data", "summary", "course_total")
    assert detail.dig("data", "classes").any? { |item| item["semester_klass_id"] == semester_klasses(:sk_math_2).id }
    assert_equal 32, detail.dig("data", "courses").size
  end

  test "communication notes expose content, evaluation and exam link" do
    student = students(:student_7_1)
    note = CommunicationNote.create!(
      student:, campuse: @campuse, semester: semesters(:semester_current),
      author: @user, happened_at: 1.day.ago, channel: "phone",
      student_issue: "作业拖延", parent_feedback: "家长希望多督促", school_plan: "每日打卡",
      score: 2, exam_record: exam_records(:record_1)
    )

    list = tool_payload(rpc("tools/call", params: {
      name: "list_communication_notes",
      arguments: { student_id: student.id, warning_only: true }
    }))
    row = list.dig("data", "rows", 0)
    assert_equal note.id, row["note_id"]
    assert_equal "作业拖延", row["student_issue"]
    assert_equal 2, row["score"]
    assert row["warning"]
    assert_equal "期中考试", row.dig("exam", "exam")
    assert_equal 1, list.dig("data", "summary", "total")

    history = tool_payload(rpc("tools/call", params: {
      name: "get_student_communications", arguments: { student_id: student.id }
    }))
    assert_equal 1, history.dig("data", "summary", "total")
    assert_equal 2, history.dig("data", "summary", "latest_score")
    assert_equal "作业拖延", history.dig("data", "notes", 0, "student_issue")
  end

  test "communication notes support score 0 without warning" do
    student = students(:student_7_1)
    note = CommunicationNote.create!(
      student:, campuse: @campuse, semester: semesters(:semester_current),
      author: @user, happened_at: 1.day.ago, channel: "phone",
      student_issue: "常规沟通", parent_feedback: "", school_plan: "", score: 0
    )

    list = tool_payload(rpc("tools/call", params: {
      name: "list_communication_notes",
      arguments: { student_id: student.id, score: 0 }
    }))
    row = list.dig("data", "rows", 0)
    assert_equal note.id, row["note_id"]
    assert_equal 0, row["score"]
    assert_equal "不需要预警", row["score_label"]
    assert_not row["warning"]

    history = tool_payload(rpc("tools/call", params: {
      name: "get_student_communications", arguments: { student_id: student.id }
    }))
    assert_equal 0, history.dig("data", "summary", "latest_score")
    assert_equal "不需要预警", history.dig("data", "summary", "latest_score_label")
    assert_not history.dig("data", "summary", "latest_warning")
  end

  test "communication notes allow a blank score for in-progress notes" do
    student = students(:student_7_1)
    note = CommunicationNote.create!(
      student:, campuse: @campuse, semester: semesters(:semester_current),
      author: @user, happened_at: 1.day.ago, channel: "phone",
      student_issue: "沟通进行中", parent_feedback: "", school_plan: "", score: nil
    )

    list = tool_payload(rpc("tools/call", params: {
      name: "list_communication_notes",
      arguments: { student_id: student.id }
    }))
    row = list.dig("data", "rows").find { |item| item["note_id"] == note.id }
    assert row
    assert_nil row["score"]
    assert_equal "进行中", row["score_label"]
    assert_not row["warning"]

    history = tool_payload(rpc("tools/call", params: {
      name: "get_student_communications", arguments: { student_id: student.id }
    }))
    assert_nil history.dig("data", "summary", "latest_score")
    assert_equal "进行中", history.dig("data", "summary", "latest_score_label")
    assert_not history.dig("data", "summary", "latest_warning")
  end

  test "communication notes exclude sales notes from list and student history" do
    student = students(:student_7_1)
    home_note = CommunicationNote.create!(
      student:, campuse: @campuse, semester: semesters(:semester_current),
      author: @user, happened_at: 2.days.ago, channel: "phone",
      student_issue: "家校沟通内容", parent_feedback: "", school_plan: "", score: 2
    )
    CommunicationNote.create!(
      student:, campuse: @campuse, semester: semesters(:semester_current),
      author: @user, happened_at: 1.day.ago, channel: "phone",
      note_type: "sales", student_issue: "销售沟通内容", parent_feedback: "", school_plan: "", intention: "not_interested", feedback: "暂无需求"
    )

    list = tool_payload(rpc("tools/call", params: {
      name: "list_communication_notes",
      arguments: { student_id: student.id }
    }))
    rows = list.dig("data", "rows")
    assert_equal [ home_note.id ], rows.map { |row| row["note_id"] }
    assert_equal 1, list.dig("data", "summary", "total")
    assert_equal 1, list.dig("data", "summary", "by_score", "2")
    assert_equal 1, list.dig("data", "summary", "warning")

    warning_list = tool_payload(rpc("tools/call", params: {
      name: "list_communication_notes",
      arguments: { student_id: student.id, warning_only: true }
    }))
    assert_equal 1, warning_list.dig("data", "summary", "total")

    history = tool_payload(rpc("tools/call", params: {
      name: "get_student_communications", arguments: { student_id: student.id }
    }))
    assert_equal 1, history.dig("data", "summary", "total")
    assert_equal 2, history.dig("data", "summary", "latest_score")
    assert_equal [ home_note.id ], history.dig("data", "notes").map { |note| note["note_id"] }
  end

  test "export_class_attendance returns a signed download link" do
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    payload = tool_payload(rpc("tools/call", params: {
      name: "export_class_attendance", arguments: { semester_klass_id: semester_klasses(:sk_math_2).id }
    }))
    url = payload.dig("data", "download_url")
    assert_match %r{/mcp/downloads/}, url

    get mcp_download_path(url.split("/").last)
    assert_response :success
    assert response.body.start_with?("PK")
  ensure
    Rails.cache = original_cache
  end

  test "export_referral_report returns a signed download link" do
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    StudentReferral.create!(referrer: students(:student_7_1), referred: students(:student_7_5))

    body = rpc("tools/call", params: { name: "export_referral_report", arguments: {} })
    payload = tool_payload(body)
    url = payload.dig("data", "download_url")
    assert_match %r{/mcp/downloads/}, url

    get mcp_download_path(url.split("/").last)
    assert_response :success
    assert response.body.start_with?("PK")
  ensure
    Rails.cache = original_cache
  end

  private
    def auth_headers
      {
        "Authorization" => "Bearer #{@raw}",
        "Accept" => "application/json, text/event-stream",
        "Content-Type" => "application/json"
      }
    end

    def rpc(method, params: nil)
      payload = { jsonrpc: "2.0", id: 1, method: }
      payload[:params] = params if params
      post mcp_path, params: payload.to_json, headers: auth_headers
      response.parsed_body
    end

    def tool_payload(body)
      JSON.parse(body.dig("result", "content", 0, "text"))
    end
end
