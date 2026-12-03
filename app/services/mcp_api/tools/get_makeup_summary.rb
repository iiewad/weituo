module McpApi
  module Tools
    class GetMakeupSummary < Base
      tool_name "get_makeup_summary"
      title "跨班补课汇总"
      description "按学期汇总跨班补课记录：补课班、课次、学员和来源班；可限定某个补课班。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          semester_klass_id: { type: "integer", description: "限定补课班 id" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, semester_klass_id: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          semester = context.require_semester!

          scope = MakeupAttendance
            .joins(:semester_klass, :student, :course, :source_semester_klass)
            .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id, grade_id: context.allowed_grade_ids })
            .includes(:semester_klass, :student, :course, :source_semester_klass)

          if semester_klass_id.present?
            klass = context.campuse.semester_klasses
              .where(grade_id: context.allowed_grade_ids, semester_id: semester.id)
              .find_by(id: semester_klass_id)
            raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

            scope = scope.where(semester_klass_id: klass.id)
          end

          rows = scope.order("courses.seq ASC").to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            semester: context.semester_hash(semester),
            summary: {
              total: rows.size,
              student_count: rows.map(&:student_id).uniq.size,
              class_count: rows.map(&:semester_klass_id).uniq.size
            },
            rows: slice.map do |record|
              {
                semester_klass_id: record.semester_klass_id,
                class_name: record.semester_klass.name,
                course_id: record.course_id,
                course_seq: record.course.seq,
                date: record.course.start_date&.iso8601,
                student_id: record.student_id,
                student: record.student.identity_label,
                source_klass: record.source_semester_klass.name
              }
            end
          }

          McpApi::Presenter.payload(context, data, filters: { semester_klass_id: }, pagination:)
        end
      end
    end
  end
end
