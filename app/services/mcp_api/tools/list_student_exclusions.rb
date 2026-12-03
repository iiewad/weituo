module McpApi
  module Tools
    class ListStudentExclusions < Base
      tool_name "list_student_exclusions"
      title "特殊学员排除名单"
      description "按学期列出特殊学员排除记录：学员、年级、状态、原因（纯文本）和审批信息。只读，不提供审批操作。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          status: { type: "string", enum: %w[pending approved rejected revoked all], description: "排除状态，默认 all" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_student_exclusions, message: "无权限查看排除名单")
          semester = context.require_semester!
          status = status.to_s
          status = "all" unless %w[pending approved rejected revoked all].include?(status)

          scope = StudentExclusion.where(
            campuse_id: context.campuse.id, semester_id: semester.id,
            student_id: context.access.editable_students(Student).select(:id)
          )
          scope = scope.where(status:) unless status == "all"
          scope = scope.includes(:student, :semester, :requested_by, :reviewed_by, :rich_text_reason)
            .order(created_at: :desc)

          rows = scope.to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            semester: context.semester_hash(semester),
            status:,
            summary: rows.group_by(&:status).transform_values(&:size),
            rows: slice.map do |exclusion|
              {
                exclusion_id: exclusion.id,
                student_id: exclusion.student_id,
                student: exclusion.student.identity_label,
                grade: exclusion.student.grade&.name,
                status: exclusion.status,
                reason: exclusion.reason&.to_plain_text.to_s.first(300).presence,
                requested_by: exclusion.requested_by&.name,
                reviewed_by: exclusion.reviewed_by&.name,
                reviewed_at: exclusion.reviewed_at&.iso8601,
                created_at: exclusion.created_at.iso8601
              }
            end
          }

          McpApi::Presenter.payload(context, data, filters: { status: }, pagination:)
        end
      end
    end
  end
end
