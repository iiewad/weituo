module McpApi
  module Server
    TOOLS = [
      Tools::GetContext,
      Tools::GetReportSummary,
      Tools::GetReportBreakdown,
      Tools::GetCategoryStudents,
      Tools::GetClassReservations,
      Tools::GetUnreservedStudents,
      Tools::GetSemesterTrend,
      Tools::GetReservationPipeline,
      Tools::ExportReport
    ].freeze

    INSTRUCTIONS = <<~TEXT.freeze
      这是培训机构校区统计报表的只读数据接口。开始分析前先调用 get_context，确认可用的学期、年级、科目和统计口径。
      所有数字都已按令牌绑定的校区和账号授权年级过滤；回答时请说明学期、分母口径（科次/人数）与分类学期，不要把「科次」和「去重人数」混用。
      需要看「为什么」时，先取班级预留，再用 get_unreserved_students 看未预留原因。
    TEXT

    def self.build(token:, base_url: nil)
      MCP::Server.new(
        name: "weituo_statistics",
        title: "统计报表数据分析",
        version: "1.0.0",
        instructions: INSTRUCTIONS,
        tools: TOOLS,
        resources: [ Resources::MetricsResource ],
        prompts: [ Prompts::RenewalAnalysis, Prompts::UnreservedFollowup ],
        server_context: { mcp_token: token, base_url: }
      )
    end
  end
end
