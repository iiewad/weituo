require "test_helper"

class McpApi::ExamScoresToolsTest < ActiveSupport::TestCase
  setup do
    @token, = McpToken.issue!(user: users(:one), campuse: campuses(:campuse_1), name: "MCP 测试")
    ExamFullScore.create!(
      exam: exams(:exam_current), grade: grades(:grade_7), subject: subjects(:math), full_score: 100
    )
  end

  test "list_exams returns the semester exams with progress" do
    payload = call_tool(McpApi::Tools::ListExams)

    assert_equal 2, payload.dig("meta", "semester", "id")
    exam = payload["data"]["exams"].sole
    assert_equal exams(:exam_current).id, exam["exam_id"]
    assert_equal "期中考试", exam["name"]
    assert_equal "midterm", exam["exam_type"]
    assert_equal "期中", exam["exam_type_label"]
    assert_equal 3, exam["covered_grades"].size
    assert_equal 1, exam["total_students"]
    assert_equal 1, exam["recorded_students"]
    assert_equal 100.0, exam["completion_rate"]
  end

  test "get_exam_scores returns scores, total and grade rank" do
    payload = call_tool(McpApi::Tools::GetExamScores, exam_id: exams(:exam_current).id)

    assert_equal 1, payload.dig("data", "summary", "total_students")
    assert_equal 1, payload.dig("data", "summary", "recorded_students")
    row = payload.dig("data", "rows").sole
    assert_equal students(:student_7_1).id, row["student_id"]
    assert_equal "7_学生1", row["name"]
    assert_equal "178.5", row["total_score"]
    assert_equal 12, row["grade_rank"]
    score = row["scores"].sole
    assert_equal "88.0", score["score"]
    assert_equal "100.0", score["full_score"]
  end

  test "get_exam_scores narrows to the account's grades" do
    manager_token, = McpToken.issue!(user: users(:two), campuse: campuses(:campuse_1), name: "MCP 经理")
    payload = call_tool(McpApi::Tools::GetExamScores, token: manager_token, exam_id: exams(:exam_current).id)

    assert_equal 0, payload.dig("data", "summary", "total_students")
    assert_empty payload.dig("data", "rows")
  end

  test "exam tools list no subjects when the exam has no collection config" do
    ExamFullScore.where(exam: exams(:exam_current)).delete_all

    list_payload = call_tool(McpApi::Tools::ListExams)
    assert_empty list_payload["data"]["exams"].sole["subjects"]

    payload = call_tool(McpApi::Tools::GetExamScores, exam_id: exams(:exam_current).id)
    assert_empty payload.dig("data", "subjects")
    assert_empty payload.dig("data", "rows").sole["scores"]
    assert_equal false, payload.dig("data", "exam", "full_scores_configured")
  end

  test "get_student_exam_scores returns the student's exam history" do
    payload = call_tool(McpApi::Tools::GetStudentExamScores, student_id: students(:student_7_1).id)

    assert_equal 1, payload.dig("data", "summary", "exams_count")
    assert_equal "178.5", payload.dig("data", "summary", "latest_total")
    exam = payload.dig("data", "exams").sole
    assert_equal "期中考试", exam["exam"]
    assert_equal "88.0", exam.dig("scores").sole["score"]
  end

  test "get_student_exam_scores refuses students outside the account's grades" do
    manager_token, = McpToken.issue!(user: users(:two), campuse: campuses(:campuse_1), name: "MCP 经理")
    response = McpApi::Tools::GetStudentExamScores.call(
      server_context: { mcp_token: manager_token }, student_id: students(:student_7_1).id
    )

    assert response.error?
    assert_match "无权访问", response.content.first[:text]
  end

  private
    def call_tool(tool, token: @token, **args)
      response = tool.call(server_context: { mcp_token: token }, **args)
      assert_not response.error?, response.content.first[:text]
      JSON.parse(response.content.first[:text])
    end
end
