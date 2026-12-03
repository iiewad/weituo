module McpApi
  module Tools
    class GetReportBreakdown < Base
      tool_name "get_report_breakdown"
      title "统计总表明细"
      description "按维度展开统计总表：subject=年级×科目，genre=年级×班型，grade=年级合计（含纯新/拓科/回流/在读）。每条同时给出分子、分母和比率，便于比较与计算。年级主任不可用。"
      input_schema(
        properties: {
          dimension: {
            type: "string", enum: %w[subject genre grade],
            description: "展开维度：subject / genre / grade"
          },
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_ids: {
            type: "array", items: { type: "integer" },
            description: "限定年级 id；不传使用账号全部授权年级"
          },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "dimension" ]
      )

      class << self
        def execute(context, dimension:, grade_ids: nil, page: nil, per_page: nil, **)
          context.require_overview!
          dimension = dimension.to_s
          raise McpApi::Error.new("dimension 只支持 subject / genre / grade") unless %w[subject genre grade].include?(dimension)

          semester = context.require_semester!
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)
          report = StatisticsReport.new(campuse: context.campuse, semester:, grade_ids: effective_grades)

          rows = case dimension
          when "subject" then subject_rows(report)
          when "genre" then genre_rows(report)
          else grade_rows(report)
          end

          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          McpApi::Presenter.payload(
            context,
            { dimension:, semester: context.semester_hash(semester), rows: slice },
            filters: { dimension:, grade_ids: effective_grades.presence },
            pagination:,
            warnings:
          )
        end

        private
          def subject_rows(report)
            report.subject_rows.map do |row|
              {
                grade_id: row.grade.id, grade: row.grade.name, level: row.grade.level,
                subject_id: row.subject.id, subject: row.subject.name,
                class_count: row.class_count, base_count: row.base_count, reserve_count: row.reserve_count,
                reserve_rate: McpApi::Presenter.rate(row.reserve_count, row.base_count)
              }
            end
          end

          def genre_rows(report)
            report.genre_rows.map do |row|
              {
                grade_id: row.grade.id, grade: row.grade.name, level: row.grade.level,
                genre: row.genre, class_count: row.class_count,
                base_count: row.base_count, reserve_count: row.reserve_count,
                reserve_rate: McpApi::Presenter.rate(row.reserve_count, row.base_count)
              }
            end
          end

          def grade_rows(report)
            report.grade_rows.map do |row|
              {
                grade_id: row.grade.id, grade: row.grade.name, level: row.grade.level,
                base_count: row.base_count, reserve_count: row.reserve_count,
                reserve_rate: McpApi::Presenter.rate(row.reserve_count, row.base_count),
                new_count: row.new_count, expand_count: row.expand_count,
                return_count: row.return_count, active_count: row.active_count
              }
            end
          end
      end
    end
  end
end
