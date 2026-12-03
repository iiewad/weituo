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

  test "lists the read-only statistics tools" do
    body = rpc("tools/list")

    assert_response :success
    names = body.dig("result", "tools").map { |tool| tool["name"] }
    assert_equal %w[
      get_context get_report_summary get_report_breakdown
      get_class_reservations get_unreserved_students get_semester_trend
    ], names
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

  test "grade directors cannot read the overview but can read class reservations" do
    director = User.create!(name: "mcp_grade_director_#{SecureRandom.hex(4)}", password: "password")
    UserCampuse.create!(
      user: director, campuse: @campuse, role: "grade_director",
      grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
    )
    _, raw = McpToken.issue!(user: director, campuse: @campuse, name: "主任")

    summary = rpc("tools/call", params: { name: "get_report_summary", arguments: {} }, token: raw)
    assert summary.dig("result", "isError")
    assert_includes summary.dig("result", "content", 0, "text"), "年级主任"

    reservations = rpc("tools/call", params: { name: "get_class_reservations", arguments: {} }, token: raw)
    assert_not reservations.dig("result", "isError")
    assert tool_payload(reservations).dig("data", "rows").all? { |row| row["grade_id"] == grades(:grade_7).id }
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
