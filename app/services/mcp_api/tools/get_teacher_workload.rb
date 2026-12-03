module McpApi
  module Tools
    class GetTeacherWorkload < Base
      tool_name "get_teacher_workload"
      title "教师工作量"
      description "按教师汇总指定学期的班级数、去重学员数、课次总数与已开课进度。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_ids: { type: "array", items: { type: "integer" }, description: "限定年级 id" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, grade_ids: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看班级")
          semester = context.require_semester!
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)

          klasses = context.campuse.semester_klasses
            .where(semester_id: semester.id, grade_id: effective_grades)
            .includes(:teacher)
            .to_a
          ids = klasses.map(&:id)
          active_pairs = KlassStudent.active.where(semester_klass_id: ids, status: "in")
            .pluck(:semester_klass_id, :student_id)
          course_counts = Course.where(semester_klass_id: ids).group(:semester_klass_id).count
          started_counts = Course.where(semester_klass_id: ids).where.not(start_date: nil).group(:semester_klass_id).count

          by_teacher = klasses.group_by(&:teacher_id)
          student_sets = Hash.new { |hash, key| hash[key] = Set.new }
          class_teacher = klasses.to_h { |klass| [ klass.id, klass.teacher_id ] }
          active_pairs.each { |class_id, student_id| student_sets[class_teacher[class_id]] << student_id }

          rows = by_teacher.map do |teacher_id, teacher_klasses|
            class_ids = teacher_klasses.map(&:id)
            total_courses = class_ids.sum { |id| course_counts[id].to_i }
            started = class_ids.sum { |id| started_counts[id].to_i }
            {
              teacher_id:,
              teacher: teacher_klasses.first.teacher&.name || "未指定",
              class_count: teacher_klasses.size,
              active_student_count: student_sets[teacher_id].size,
              course_total: total_courses,
              course_started: started,
              course_progress: McpApi::Presenter.rate(started, total_courses)
            }
          end
          rows.sort_by! { |row| [ -row[:active_student_count], -row[:class_count], row[:teacher] ] }
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          McpApi::Presenter.payload(
            context,
            { semester: context.semester_hash(semester), rows: slice },
            filters: { grade_ids: effective_grades.presence },
            pagination:, warnings:
          )
        end
      end
    end
  end
end
