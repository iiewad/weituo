module McpApi
  module Tools
    class GetSemesterTrend < Base
      tool_name "get_semester_trend"
      title "学期新增趋势"
      description "按学期×年级返回在读人数、纯新、拓科、回流人数及比例，用于跨学期趋势。分类规则以每个学期的下一学期为分类学期。年级主任不可用。"
      input_schema(
        properties: {
          grade_ids: {
            type: "array", items: { type: "integer" },
            description: "限定年级 id；不传使用账号全部授权年级"
          },
          from_seq: { type: "integer", description: "起始学期 seq（含）" },
          to_seq: { type: "integer", description: "结束学期 seq（含）" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, grade_ids: nil, from_seq: nil, to_seq: nil, page: nil, per_page: nil, **)
          context.require_overview!
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)

          report = GradeReport.new(campuse: context.campuse, grade_ids: effective_grades)
          rows = report.rows

          from = Integer(from_seq, exception: false)
          to = Integer(to_seq, exception: false)
          rows = rows.select { |row| row.semester.seq >= from } if from
          rows = rows.select { |row| row.semester.seq <= to } if to
          rows = rows.sort_by { |row| [ -row.semester.seq, row.grade.level ] }

          mapped = rows.map do |row|
            {
              semester_id: row.semester.id,
              semester: row.semester.name,
              seq: row.semester.seq,
              grade_id: row.grade.id,
              grade: row.grade.name,
              active_count: row.active_count,
              new_count: row.new_count,
              expand_count: row.expand_count,
              return_count: row.return_count,
              new_rate: row.new_rate,
              expand_rate: row.expand_rate,
              return_rate: row.return_rate
            }
          end

          slice, pagination = McpApi::Presenter.paginate(mapped, page:, per_page:)

          data = {
            summary: {
              semester_count: rows.map { |row| row.semester.id }.uniq.size,
              active_count: rows.sum(&:active_count),
              new_count: rows.sum(&:new_count),
              expand_count: rows.sum(&:expand_count),
              return_count: rows.sum(&:return_count)
            },
            rows: slice
          }

          McpApi::Presenter.payload(
            context, data,
            filters: { grade_ids: effective_grades.presence, from_seq: from, to_seq: to },
            pagination:, warnings:
          )
        end
      end
    end
  end
end
