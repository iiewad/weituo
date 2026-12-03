module McpApi
  module Server
    REPORT_TOOLS = [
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

    OPERATION_TOOLS = [
      Tools::GetContext,
      Tools::GetReferralOverview,
      Tools::GetReferralRecords,
      Tools::ExportReferralReport,
      Tools::SearchStudents,
      Tools::GetStudentProfile,
      Tools::GetStudentAttendance,
      Tools::ListClasses,
      Tools::GetClassDetail,
      Tools::GetClassAttendance,
      Tools::ExportClassAttendance,
      Tools::ListCourses,
      Tools::GetCourseAttendance,
      Tools::GetStudentSchedule,
      Tools::GetTeacherWorkload,
      Tools::GetAttendanceSummary,
      Tools::GetAbsentees,
      Tools::ListAttendances,
      Tools::GetMakeupSummary,
      Tools::GetReservationDetails,
      Tools::ListStudentExclusions,
      Tools::ListSemesters,
      Tools::ListGradeSubjects,
      Tools::ListDaySchools,
      Tools::ListCampusUsers,
      Tools::ListTeachers,
      Tools::GetTeacherDetail
    ].freeze

    REPORT_INSTRUCTIONS = <<~TEXT.freeze
      这是培训机构校区统计报表的只读数据接口。开始分析前先调用 get_context，确认可用的学期、年级、科目和统计口径。
      所有数字都已按令牌绑定的校区和账号授权年级过滤；回答时请说明学期、分母口径（科次/人数）与分类学期，不要把「科次」和「去重人数」混用。
      需要看「为什么」时，先取班级预留，再用 get_unreserved_students 看未预留原因。
    TEXT

    OPERATION_INSTRUCTIONS = <<~TEXT.freeze
      这是培训机构校区运营数据的只读接口。开始前先调用 get_context，确认校区、学期和授权年级。
      学员、推荐、班级、考勤和排除数据都按令牌校区与授权年级过滤；只返回姓名和业务状态，不返回手机、监护人、住址或备注。
      回答时说明统计口径、时间范围和样本量；考勤默认看聚合，需要明细时再按班级/课次查询。
    TEXT

    def self.build(token:, base_url: nil, tool_set: :reports)
      tool_set = tool_set.to_sym
      tools = tool_set == :operations ? OPERATION_TOOLS : REPORT_TOOLS
      name = tool_set == :operations ? "weituo_operations" : "weituo_statistics"
      title = tool_set == :operations ? "校区运营数据" : "统计报表数据分析"
      instructions = tool_set == :operations ? OPERATION_INSTRUCTIONS : REPORT_INSTRUCTIONS

      MCP::Server.new(
        name:,
        title:,
        version: "1.0.0",
        instructions:,
        tools:,
        resources: [ Resources::MetricsResource ],
        prompts: tool_set == :operations ? [] : [ Prompts::RenewalAnalysis, Prompts::UnreservedFollowup ],
        server_context: { mcp_token: token, base_url: }
      )
    end
  end
end
