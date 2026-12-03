module McpApi
  module Tools
    class GetReportSummary < Base
      tool_name "get_report_summary"
      title "统计总表汇总"
      description "统计总表的整体情况：班级数、基数（科次）、实际预留（科次）、预留率、预留去重人数、分类学期在读人数，以及按年级/科目/班型的汇总和纯新/拓科/回流计数。数字与网页统计总表一致。年级主任不可用。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_ids: {
            type: "array", items: { type: "integer" },
            description: "限定年级 id；不传使用账号全部授权年级"
          }
        },
        required: []
      )

      class << self
        def execute(context, grade_ids: nil, **)
          context.require_overview!
          semester = context.require_semester!
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)
          report = StatisticsReport.new(campuse: context.campuse, semester:, grade_ids: effective_grades)
          grades_by_id = report.grades.index_by(&:id)

          data = {
            semester: context.semester_hash(semester),
            classification_semester: context.semester_hash(report.classification_semester),
            summary: report.summary,
            grade_rows: report.grade_rows.map do |row|
              {
                grade_id: row.grade.id,
                grade: row.grade.name,
                level: row.grade.level,
                base_count: row.base_count,
                reserve_count: row.reserve_count,
                reserve_rate: McpApi::Presenter.rate(row.reserve_count, row.base_count),
                new_count: row.new_count,
                expand_count: row.expand_count,
                return_count: row.return_count,
                active_count: row.active_count
              }
            end,
            subject_totals: report.subject_totals.map do |subject, base_count, reserve_count|
              {
                subject_id: subject.id, subject: subject.name, base_count:, reserve_count:,
                reserve_rate: McpApi::Presenter.rate(reserve_count, base_count)
              }
            end,
            genre_totals: report.genre_totals.map do |genre, base_count, reserve_count|
              {
                genre:, base_count:, reserve_count:,
                reserve_rate: McpApi::Presenter.rate(reserve_count, base_count)
              }
            end,
            categories: report.category_rows.map do |row|
              {
                key: row.key, label: row.label, count: row.count, description: row.description,
                grade_counts: row.grade_counts.map do |grade_id, count|
                  { grade_id:, grade: grades_by_id[grade_id]&.name, count: }
                end
              }
            end
          }

          McpApi::Presenter.payload(
            context, data,
            filters: { grade_ids: effective_grades.presence },
            warnings:,
            excluded_students: excluded_count(context)
          )
        end

        private
          def excluded_count(context)
            StudentExclusion.approved
              .where(campuse_id: context.campuse.id, semester_id: context.semester.id)
              .where(student_id: context.access.editable_students(Student).select(:id))
              .count
          end
      end
    end
  end
end
