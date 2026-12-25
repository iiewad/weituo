module McpApi
  module Tools
    class ExportClassAttendance < Base
      tool_name "export_class_attendance"
      title "导出班级考勤表"
      description "导出单个班级的考勤表 xlsx（与班级页「导出」一致），返回 15 分钟内有效的签名下载链接。"
      input_schema(
        properties: {
          semester_klass_id: { type: "integer", description: "班级 id" }
        },
        required: [ "semester_klass_id" ]
      )

      CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

      class << self
        def execute(context, semester_klass_id:, **)
          context.require_capability!(:manage_klasses, message: "无权限查看班级")
          context.require_capability!(:export_reports, message: "无权限导出班级考勤")

          klass = context.campuse.semester_klasses
            .where(grade_id: context.allowed_grade_ids)
            .includes(:grade, :subject, :teacher, :semester, :campuse, :time_slot, :classroom)
            .find_by(id: semester_klass_id)
          raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

          binary = AttendanceSheet.new(klass, sheet_name: sheet_name(klass)).to_xlsx
          link = McpApi::ExportLink.create(
            context, binary:,
            filename: "班级考勤表-#{klass.name}-#{context.campuse.name}.xlsx",
            content_type: CONTENT_TYPE
          )

          McpApi::Presenter.payload(context, link)
        end

        private
          def sheet_name(klass)
            "#{klass.grade.name}-#{klass.name}".gsub(/[\[\]:*?\/\\]/, "-")[0, 31]
          end
      end
    end
  end
end
