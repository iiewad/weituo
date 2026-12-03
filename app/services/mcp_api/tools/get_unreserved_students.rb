module McpApi
  module Tools
    class GetUnreservedStudents < Base
      tool_name "get_unreserved_students"
      title "班级未预留名单"
      description "列出某个班级未预留的学员及原因：下学期未报同科目、已退课/转出、已上课但未达最少次数、已登记预留待分班、暂无下学期。用于「为什么没续报」的归因。"
      input_schema(
        properties: {
          semester_klass_id: { type: "integer", description: "班级 id（从 get_class_reservations 获取）" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "semester_klass_id" ]
      )

      class << self
        def execute(context, semester_klass_id:, page: nil, per_page: nil, **)
          context.require_capability!(:view_reports, message: "无权限查看统计报表")

          klass = context.campuse.semester_klasses
            .where(grade_id: context.allowed_grade_ids)
            .includes(:grade, :subject, :teacher)
            .find_by(id: semester_klass_id)
          raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

          report = StatementReport.new(
            [ klass ], campuse: context.campuse,
            reserve_min_attendances: context.campuse.reserve_min_attendances,
            include_rosters: true
          )
          row = report.rows.first
          raise McpApi::Error.new("班级报表生成失败", code: "internal_error") unless row

          entries = row.unreserved_students.map do |entry|
            { student_id: entry.student_id, name: entry.name, reason: entry.detail }
          end
          slice, pagination = McpApi::Presenter.paginate(entries, page:, per_page:)

          data = {
            semester_klass: {
              id: klass.id, name: klass.name,
              grade: klass.grade.name, subject: klass.subject.name,
              teacher: klass.teacher&.name, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre]
            },
            summary: {
              active_count: row.active_count,
              reserve_count: row.reserve_count,
              unreserved_count: row.unreserved_count,
              reserve_rate: row.reserve_rate,
              reserve_min_attendances: context.campuse.reserve_min_attendances
            },
            rows: slice
          }

          McpApi::Presenter.payload(context, data, semester: klass.semester, pagination:)
        end
      end
    end
  end
end
