module McpApi
  module Tools
    class GetCategoryStudents < Base
      tool_name "get_category_students"
      title "纯新/拓科/回流学员名单"
      description "按分类学期列出纯新（new）、拓科（expand）或回流（return）学员及说明，可按年级筛选。分类学期是统计学期的下一学期，没有下学期时回落到统计学期。年级主任不可用。"
      input_schema(
        properties: {
          category: { type: "string", enum: %w[new expand return], description: "分类：new=纯新 / expand=拓科 / return=回流" },
          semester_id: { type: [ "integer", "string" ], description: "统计学期 id 或 current；不传使用当前学期" },
          grade_id: { type: "integer", description: "限定年级 id" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "category" ]
      )

      class << self
        def execute(context, category:, grade_id: nil, page: nil, per_page: nil, **)
          context.require_overview!
          semester = context.require_semester!
          category = category.to_s
          raise McpApi::Error.new("category 只支持 new / expand / return") unless %w[new expand return].include?(category)

          grade = grade_id.present? ? context.grade_in_scope!(grade_id) : nil
          report = StatisticsReport.new(
            campuse: context.campuse, semester:,
            grade_ids: context.allowed_grade_ids
          )
          entries = report.detail_entries(category)
          entries = entries.select { |row| row.grade.id == grade.id } if grade

          rows = entries.map do |row|
            entry = row.entry
            {
              grade_id: row.grade.id,
              grade: row.grade.name,
              student_id: entry.student_id,
              name: entry.name,
              detail: entry.detail,
              subjects: entry.subjects,
              added_subjects: entry.added_subjects.presence
            }.compact
          end

          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            category:,
            category_title: report.category_title(category),
            classification_semester: context.semester_hash(report.classification_semester),
            rows: slice
          }

          McpApi::Presenter.payload(
            context, data,
            filters: { category:, grade_id: grade&.id },
            pagination:,
            excluded_students: context.excluded_student_count
          )
        end
      end
    end
  end
end
