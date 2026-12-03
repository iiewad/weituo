module McpApi
  module Tools
    class GetContext < Base
      tool_name "get_context"
      title "获取统计上下文"
      description "返回令牌绑定的校区、可查询学期（含当前学期）、年级、科目、班型和统计口径。任何分析开始前先调用一次。只读。"
      input_schema(properties: {}, required: [])

      class << self
        def execute(context, **)
          data = {
            school: { id: context.campuse.school_id, name: context.campuse.school&.name },
            campus: { id: context.campuse.id, name: context.campuse.name },
            default_semester_id: context.semester&.id,
            semesters: context.campuse.semesters.order(seq: :desc).map do |semester|
              { id: semester.id, name: semester.name, seq: semester.seq, current: semester.current }
            end,
            grades: context.campuse.grades.where(id: context.allowed_grade_ids).order(:level).map do |grade|
              { id: grade.id, name: grade.name, level: grade.level }
            end,
            subjects: context.campuse.subjects.order(:name).map do |subject|
              { id: subject.id, name: subject.name }
            end,
            genres: SemesterKlass::GENRE_MAP.map do |label, code|
              { code:, label:, group: StatisticsReport::GENRE_GROUP[code] || label }
            end,
            reserve_min_attendances: context.campuse.reserve_min_attendances,
            classification_rule: "纯新/拓科/回流按统计学期的下一学期（分类学期）统计",
            capabilities: AdminAccess::CAPABILITIES.fetch(context.role, []).map(&:to_s),
            metric_definitions: McpApi::Metrics::DEFINITIONS
          }

          McpApi::Presenter.payload(context, data)
        end
      end
    end
  end
end
