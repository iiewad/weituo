module McpApi
  module Tools
    class ListTeachers < Base
      tool_name "list_teachers"
      title "教师列表"
      description "列出当前校区教师及科目、当前学期班级数、去重学员数和课次进度；可按科目和是否存档筛选。不返回手机号。"
      input_schema(
        properties: {
          subject_id: { type: "integer", description: "限定科目 id" },
          status: { type: "string", enum: %w[active archived all], description: "教师状态；默认 active" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 50，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, subject_id: nil, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_teachers, message: "无权限查看教师")
          status = status.to_s
          status = "active" unless %w[active archived all].include?(status)

          scope = context.campuse.teachers.includes(:subject).order(:name)
          scope = scope.active if status == "active"
          scope = scope.archived if status == "archived"
          if subject_id.present?
            scope = scope.where(subject_id: context.subject_in_scope!(subject_id).id)
          end

          teachers = scope.to_a
          slice, pagination = McpApi::Presenter.paginate(teachers, page:, per_page: per_page || 50)
          counts = workload_counts(context, slice.map(&:id))

          rows = slice.map do |teacher|
            row = counts[teacher.id] || { class_count: 0, active_student_count: 0, course_total: 0, course_started: 0 }
            {
              teacher_id: teacher.id, name: teacher.name,
              subject_id: teacher.subject_id, subject: teacher.subject&.name,
              archived: teacher.archived_at.present?,
              **row,
              course_progress: McpApi::Presenter.rate(row[:course_started], row[:course_total])
            }
          end

          McpApi::Presenter.payload(
            context, { teacher_count: teachers.size, rows: },
            filters: { subject_id:, status: }, pagination:
          )
        end

        private
          def workload_counts(context, teacher_ids)
            return {} if teacher_ids.empty? || context.semester.nil?

            klasses = context.campuse.semester_klasses
              .where(semester_id: context.semester.id, teacher_id: teacher_ids)
              .includes(:courses)
              .to_a
            active_pairs = KlassStudent.active
              .where(semester_klass_id: klasses.map(&:id), status: "in")
              .pluck(:semester_klass_id, :student_id)
            class_teacher = klasses.to_h { |klass| [ klass.id, klass.teacher_id ] }
            students = Hash.new { |hash, key| hash[key] = Set.new }
            active_pairs.each { |class_id, student_id| students[class_teacher[class_id]] << student_id }

            klasses.group_by(&:teacher_id).to_h do |teacher_id, teacher_klasses|
              total = teacher_klasses.sum { |klass| klass.courses.size }
              started = teacher_klasses.sum { |klass| klass.courses.count(&:started?) }
              [
                teacher_id,
                {
                  class_count: teacher_klasses.size,
                  active_student_count: students[teacher_id].size,
                  course_total: total, course_started: started
                }
              ]
            end
          end
      end
    end
  end
end
