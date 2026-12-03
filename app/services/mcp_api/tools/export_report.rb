module McpApi
  module Tools
    class ExportReport < Base
      tool_name "export_report"
      title "导出统计报表"
      description "生成与网页「导出统计总表」一致的完整 xlsx（10 个 Sheet），返回 15 分钟内有效的签名下载链接。仅管理员/主管可用。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "统计学期 id 或 current；不传使用当前学期" },
          grade_ids: {
            type: "array", items: { type: "integer" },
            description: "限定年级 id；不传使用账号全部授权年级"
          }
        },
        required: []
      )

      EXPIRES_IN = 15.minutes
      CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

      class << self
        def execute(context, grade_ids: nil, **)
          context.require_capability!(:export_reports, message: "无权限导出统计报表")
          semester = context.require_semester!
          raise McpApi::Error.new("导出地址未配置", code: "internal_error") if context.base_url.blank?

          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)
          summary_report = StatisticsReport.new(
            campuse: context.campuse, semester:, grade_ids: effective_grades
          )
          statement_scope = context.campuse.semester_klasses.where(
            semester_id: semester.id, grade_id: effective_grades
          )
          statement_report = StatementReport.new(
            statement_scope, campuse: context.campuse,
            reserve_min_attendances: context.campuse.reserve_min_attendances
          )
          grade_report = GradeReport.new(campuse: context.campuse, grade_ids: effective_grades, semester_id: semester.id)
          filter_summary = export_filter_summary(context, semester, effective_grades)

          binary = StatisticsSheet.new(
            report: summary_report,
            statement_report:,
            statement_filter_summary: filter_summary,
            grade_report:,
            grade_filter_summary: filter_summary
          ).to_xlsx

          key = SecureRandom.urlsafe_base64(24)
          Rails.cache.write(cache_key(key), binary, expires_in: EXPIRES_IN)
          token = Rails.application.message_verifier("mcp_export").generate(
            { key:, filename: filename_for(context, semester) },
            expires_in: EXPIRES_IN, purpose: "mcp_export"
          )

          data = {
            download_url: "#{context.base_url}/mcp/downloads/#{token}",
            filename: filename_for(context, semester),
            content_type: CONTENT_TYPE,
            expires_in_seconds: EXPIRES_IN.to_i
          }

          McpApi::Presenter.payload(
            context, data,
            filters: { grade_ids: effective_grades.presence },
            warnings:,
            excluded_students: context.excluded_student_count
          )
        end

        def cache_key(key)
          "mcp_export:#{key}"
        end

        private
          def filename_for(context, semester)
            "统计报表-#{semester.name}-#{context.campuse.name}.xlsx"
          end

          def export_filter_summary(context, semester, grade_ids)
            grade_names = context.campuse.grades.where(id: grade_ids).order(:level).pluck(:name)
            parts = [ "学期：#{semester.name}" ]
            parts << "年级：#{grade_names.join("、")}" if grade_names.any?
            parts.join(" · ")
          end
      end
    end
  end
end
