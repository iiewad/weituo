require "test_helper"

class McpTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @campuse = campuses(:campuse_1)
    @token, @raw = McpToken.issue!(user: @user, campuse: @campuse, name: "集成测试")
  end

  test "rejects requests without a bearer token" do
    post mcp_path, params: { jsonrpc: "2.0", id: 1, method: "tools/list" }.to_json,
      headers: { "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream" }

    assert_response :unauthorized
    assert_match "Bearer", response.headers["WWW-Authenticate"]
    assert_equal(-32001, response.parsed_body.dig("error", "code"))
  end

  test "rejects revoked tokens" do
    @token.revoke!

    body = rpc("tools/list", token: @raw)

    assert_response :unauthorized
    assert_equal(-32001, body.dig("error", "code"))
  end

  test "lists every statistics and operations tool" do
    body = rpc("tools/list")

    assert_response :success
    names = body.dig("result", "tools").map { |tool| tool["name"] }
    assert_equal %w[
      get_context get_report_summary get_report_breakdown get_category_students
      get_class_reservations get_unreserved_students get_semester_trend
      get_reservation_pipeline export_report
      get_referral_overview get_referral_records export_referral_report
      search_students get_student_profile get_student_attendance
      list_classes get_class_detail get_class_attendance export_class_attendance
      list_courses get_course_attendance get_student_schedule get_teacher_workload
      get_attendance_summary get_absentees list_attendances get_makeup_summary
      get_reservation_details list_student_exclusions
      list_communication_notes get_student_communications
      list_exams get_exam_scores get_student_exam_scores
      list_semesters list_grade_subjects list_day_schools list_campus_users
      list_teachers get_teacher_detail
    ], names
  end

  test "legacy operations address serves the merged tool list" do
    post "/mcp/operations", params: { jsonrpc: "2.0", id: 1, method: "tools/list" }.to_json,
      headers: auth_headers(@raw)

    assert_response :success
    names = response.parsed_body.dig("result", "tools").map { |tool| tool["name"] }
    assert_equal 40, names.size
    assert_includes names, "get_class_attendance"
  end

  test "get_context exposes the token campus and authorized grades" do
    body = rpc("tools/call", params: { name: "get_context", arguments: {} })

    assert_response :success
    payload = tool_payload(body)
    assert_equal @campuse.name, payload.dig("meta", "campuse", "name")
    assert_equal @campuse.id, payload.dig("meta", "campuse", "id")
    assert_equal semesters(:semester_current).id, payload.dig("data", "default_semester_id")
    assert_equal [ 7, 8, 9 ], payload.dig("data", "grades").map { |grade| grade["level"] }
    assert_equal "admin", payload.dig("meta", "role")
    assert_includes payload.dig("data", "capabilities"), "view_reports"
    assert payload.dig("data", "metric_definitions").any?
  end

  test "get_report_summary matches the statistics report model" do
    body = rpc("tools/call", params: { name: "get_report_summary", arguments: {} })

    assert_response :success
    payload = tool_payload(body)
    report = StatisticsReport.new(
      campuse: @campuse, semester: semesters(:semester_current), grade_ids: [ 7, 8, 9 ]
    )

    assert_equal report.summary[:class_count], payload.dig("data", "summary", "class_count")
    assert_equal report.summary[:base_count], payload.dig("data", "summary", "base_count")
    assert_equal report.summary[:reserve_count], payload.dig("data", "summary", "reserve_count")
    assert_equal report.summary[:reserved_person_count], payload.dig("data", "summary", "reserved_person_count")
    assert_equal semesters(:semester_next).id, payload.dig("data", "classification_semester", "id")
  end

  test "get_class_reservations filters by grade and paginates" do
    body = rpc("tools/call", params: {
      name: "get_class_reservations",
      arguments: { grade_id: grades(:grade_7).id, per_page: 1 }
    })

    assert_response :success
    payload = tool_payload(body)
    assert_equal 1, payload.dig("pagination", "per_page")
    assert payload.dig("data", "rows").all? { |row| row["grade_id"] == grades(:grade_7).id }
    assert_operator payload.dig("pagination", "total"), :>=, payload.dig("data", "rows").size
  end

  test "get_unreserved_students rejects classes outside the authorized grades" do
    manager_token, manager_raw = McpToken.issue!(user: users(:two), campuse: @campuse, name: "主管")

    body = rpc("tools/call", params: {
      name: "get_unreserved_students",
      arguments: { semester_klass_id: semester_klasses(:sk_math_2).id }
    }, token: manager_raw)

    assert_response :success
    assert body.dig("result", "isError")
    assert_includes body.dig("result", "content", 0, "text"), "班级不存在或无权访问"
  ensure
    manager_token&.revoke!
  end

  test "grade directors cannot read report tools but can read reservation data" do
    director = User.create!(name: "mcp_grade_director_#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    _, raw = McpToken.issue!(user: director, campuse: @campuse, name: "主任")
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG",
      source_semester: semesters(:semester_current),
      source_semester_klass: semester_klasses(:sk_math_2)
    )

    summary = rpc("tools/call", params: { name: "get_report_summary", arguments: {} }, token: raw)
    assert summary.dig("result", "isError")
    assert_includes summary.dig("result", "content", 0, "text"), "无权限查看统计报表"

    reservations = rpc("tools/call", params: { name: "get_class_reservations", arguments: {} }, token: raw)
    assert reservations.dig("result", "isError")
    assert_includes reservations.dig("result", "content", 0, "text"), "无权限查看统计报表"

    pipeline = rpc("tools/call", params: { name: "get_reservation_pipeline", arguments: {} }, token: raw)
    assert_not pipeline.dig("result", "isError")
    rows = tool_payload(pipeline).dig("data", "rows")
    assert rows.any? { |row| row["grade_id"] == grades(:grade_7).id }
    assert rows.all? { |row| row["grade_id"] == grades(:grade_7).id }
  end

  test "get_semester_trend respects the seq range" do
    body = rpc("tools/call", params: {
      name: "get_semester_trend",
      arguments: { from_seq: semesters(:semester_current).seq, to_seq: semesters(:semester_current).seq }
    })

    assert_response :success
    payload = tool_payload(body)
    assert payload.dig("data", "rows").all? { |row| row["seq"] == semesters(:semester_current).seq }
  end

  test "get_report_breakdown returns long-format rows with denominators" do
    body = rpc("tools/call", params: {
      name: "get_report_breakdown",
      arguments: { dimension: "subject", per_page: 100 }
    })

    assert_response :success
    payload = tool_payload(body)
    rows = payload.dig("data", "rows")
    assert rows.any?
    rows.each do |row|
      assert row.key?("base_count")
      assert row.key?("reserve_count")
      assert row.key?("reserve_rate")
    end
  end

  test "records each tool call for auditing" do
    assert_difference -> { McpCall.count }, 1 do
      rpc("tools/call", params: { name: "get_context", arguments: {} })
    end

    call = McpCall.last
    assert_equal @token, call.mcp_token
    assert_equal "get_context", call.tool
    assert_equal "ok", call.status
  end


  test "get_category_students returns students of the classification semester" do
    klass = SemesterKlass.create!(
      campuse: @campuse, semester: semesters(:semester_next), grade: grades(:grade_7),
      subject: subjects(:math), teacher: teachers(:math_teacher_1), genre: "TG", seq: 10, times: 16
    )
    students(:student_7_2).join_klass(klass)

    body = rpc("tools/call", params: {
      name: "get_category_students",
      arguments: { category: "new", semester_id: semesters(:semester_current).id, per_page: 100 }
    })

    assert_response :success
    payload = tool_payload(body)
    assert_equal "纯新生", payload.dig("data", "category_title")
    assert payload.dig("data", "rows").any? { |row| row["student_id"] == students(:student_7_2).id }
  end

  test "get_reservation_pipeline groups reservations for the next semester" do
    Reservation.create!(
      student: students(:student_7_1), semester: semesters(:semester_next),
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG",
      source_semester: semesters(:semester_current)
    )

    body = rpc("tools/call", params: {
      name: "get_reservation_pipeline",
      arguments: { semester_id: semesters(:semester_current).id }
    })

    assert_response :success
    payload = tool_payload(body)
    assert_equal semesters(:semester_next).id, payload.dig("data", "target_semester", "id")
    assert_equal 1, payload.dig("data", "summary", "total_count")
    row = payload.dig("data", "rows").find do |item|
      item["grade_id"] == grades(:grade_7).id && item["subject_id"] == subjects(:math).id
    end
    assert_equal 1, row["pending_count"]
  end

  test "export_report returns a signed download link" do
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    body = rpc("tools/call", params: { name: "export_report", arguments: {} })

    assert_response :success
    payload = tool_payload(body)
    url = payload.dig("data", "download_url")
    assert_match %r{/mcp/downloads/}, url
    assert_equal 900, payload.dig("data", "expires_in_seconds")

    get mcp_download_path(url.split("/").last)

    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert response.body.start_with?("PK")
  ensure
    Rails.cache = original_cache
  end

  test "serves the metrics resource and analysis prompts" do
    resources = rpc("resources/list")
    assert_includes resources.dig("result", "resources").map { |item| item["uri"] }, "weituo://metrics"

    read = rpc("resources/read", params: { uri: "weituo://metrics" })
    assert_includes read.dig("result", "contents", 0, "text"), "基数（科次）"

    prompts = rpc("prompts/list")
    assert_equal %w[renewal_analysis unreserved_followup],
      prompts.dig("result", "prompts").map { |item| item["name"] }

    prompt = rpc("prompts/get", params: { name: "renewal_analysis", arguments: {} })
    assert_includes prompt.dig("result", "messages", 0, "content", "text"), "get_report_summary"
  end

  private
    def auth_headers(raw)
      {
        "Authorization" => "Bearer #{raw}",
        "Accept" => "application/json, text/event-stream",
        "Content-Type" => "application/json"
      }
    end

    def rpc(method, params: nil, token: @raw)
      payload = { jsonrpc: "2.0", id: 1, method: }
      payload[:params] = params if params
      post mcp_path, params: payload.to_json, headers: auth_headers(token)
      response.parsed_body
    end

    def tool_payload(body)
      JSON.parse(body.dig("result", "content", 0, "text"))
    end
end
