module McpApi
  module Tools
    class ListGradeSubjects < Base
      tool_name "list_grade_subjects"
      title "年级科目配置"
      description "列出指定学期各年级开设的科目与默认课次数（年级科目管理配置）。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" }
        },
        required: []
      )

      class << self
        def execute(context, **)
          context.require_capability!(:manage_grade_subjects, message: "无权限查看年级科目配置")
          semester = context.require_semester!

          rows = GradeSubject
            .where(campuse_id: context.campuse.id, semester_id: semester.id)
            .joins(:grade, :subject)
            .order("grades.level ASC, subjects.name ASC")
            .map do |config|
              {
                grade_id: config.grade_id, grade: config.grade.name,
                subject_id: config.subject_id, subject: config.subject.name,
                times: config.times
              }
            end

          McpApi::Presenter.payload(
            context,
            { semester: context.semester_hash(semester), rows: }
          )
        end
      end
    end
  end
end
