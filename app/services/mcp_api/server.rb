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
      Tools::ExportReport,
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
      Tools::ListCommunicationNotes,
      Tools::GetStudentCommunications,
      Tools::ListExams,
      Tools::GetExamScores,
      Tools::GetStudentExamScores,
      Tools::ListSemesters,
      Tools::ListGradeSubjects,
      Tools::ListDaySchools,
      Tools::ListCampusUsers,
      Tools::ListTeachers,
      Tools::GetTeacherDetail
    ].freeze

    INSTRUCTIONS = <<~TEXT.freeze
      这是培训机构校区统计报表与运营数据的只读接口。开始分析前先调用 get_context，确认校区、学期、授权年级、科目和统计口径。
      所有数据都已按令牌绑定的校区和账号授权年级过滤；回答时请说明统计口径、时间范围和样本量，不要把「科次」和「去重人数」混用。
      报表类问题先看统计总表/分类，需要看「为什么」时再取班级预留和未预留名单；运营类问题按推荐、学员、班级、课次、考勤的顺序取数，考勤默认看聚合，需要明细时再按班级/课次查询。
      成绩类问题先用 list_exams 找到考试，再用 get_exam_scores 看应录名单与各科成绩；单个学员的历次成绩用 get_student_exam_scores。成绩只读，不能修改。
      家校沟通先用 list_communication_notes 按学员 / 年级 / 评价 / 预警筛选，单个学员的沟通历史用 get_student_communications；沟通记录可返回三段内容、评价与关联成绩。
      只返回姓名和业务状态，不返回手机、监护人联系方式、住址或备注；家校沟通内容除外。
    TEXT

    def self.build(token:, base_url: nil)
      MCP::Server.new(
        name: "weituo",
        title: "校区统计与运营数据",
        version: "1.3.0",
        instructions: INSTRUCTIONS,
        tools: TOOLS,
        resources: [ Resources::MetricsResource ],
        prompts: [ Prompts::RenewalAnalysis, Prompts::UnreservedFollowup ],
        server_context: { mcp_token: token, base_url: }
      )
    end
  end
end
