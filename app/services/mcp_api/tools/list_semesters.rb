module McpApi
  module Tools
    class ListSemesters < Base
      tool_name "list_semesters"
      title "学期列表"
      description "列出当前校区的全部学期、序号、是否当前学期和班级数，用于确认数据所属学期。"
      input_schema(properties: {}, required: [])

      class << self
        def execute(context, **)
          context.require_capability!(:manage_semesters, message: "无权限查看学期")
          semesters = context.campuse.semesters.order(seq: :desc).to_a
          class_counts = SemesterKlass
            .where(campuse_id: context.campuse.id, semester_id: semesters.map(&:id))
            .group(:semester_id).count

          rows = semesters.map do |semester|
            {
              id: semester.id, name: semester.name, seq: semester.seq,
              current: semester.current,
              class_count: class_counts[semester.id].to_i
            }
          end

          McpApi::Presenter.payload(
            context,
            { current_semester_id: context.semester&.id, semesters: rows }
          )
        end
      end
    end
  end
end
