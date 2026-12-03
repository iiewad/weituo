module McpApi
  module Tools
    class ListDaySchools < Base
      tool_name "list_day_schools"
      title "日校列表"
      description "列出当前校区的日校及学员人数（仅统计账号授权年级、未删除学员）。"
      input_schema(
        properties: {
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 50，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, page: nil, per_page: nil, **)
          context.require_capability!(:manage_day_schools, message: "无权限查看日校")
          schools = context.campuse.day_schools.order(:name).to_a
          slice, pagination = McpApi::Presenter.paginate(schools, page:, per_page: per_page || 50)
          counts = Student
            .where(campuse_id: context.campuse.id, grade_id: context.allowed_grade_ids,
                   day_school_id: slice.map(&:id), deleted_at: nil)
            .group(:day_school_id).count

          rows = slice.map do |school|
            { day_school_id: school.id, name: school.name, student_count: counts[school.id].to_i }
          end

          McpApi::Presenter.payload(context, { day_school_count: schools.size, rows: }, pagination:)
        end
      end
    end
  end
end
