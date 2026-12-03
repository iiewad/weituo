module McpApi
  module Tools
    class GetAbsentees < Base
      tool_name "get_absentees"
      title "缺课名单"
      description "列出某个班级（或某个课次）缺课 / 事假 / 病假的学员及课次。用于课后提醒与补课跟进。"
      input_schema(
        properties: {
          semester_klass_id: { type: "integer", description: "班级 id" },
          course_id: { type: "integer", description: "课次 id；不传看整班" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "semester_klass_id" ]
      )

      class << self
        def execute(context, semester_klass_id:, course_id: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          klass = context.campuse.semester_klasses
            .where(grade_id: context.allowed_grade_ids)
            .includes(:grade, :subject, :teacher)
            .find_by(id: semester_klass_id)
          raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

          scope = Attendance.joins(:course, klass_student: :semester_klass)
            .where(klass_students: { semester_klass_id: klass.id })
            .where(status: MakeupAttendance::SOURCE_STATUSES)
            .includes(:course, klass_student: :student)
          if course_id.present?
            course = klass.courses.find_by(id: course_id)
            raise McpApi::Error.new("课次不存在或不属于该班级", code: "not_found") unless course

            scope = scope.where(course_id: course.id)
          end

          rows = scope.order("courses.seq ASC, klass_students.student_id ASC").to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            semester_klass: { id: klass.id, name: klass.name, grade: klass.grade&.name, subject: klass.subject&.name },
            summary: { total: rows.size, counts: rows.group_by(&:status).transform_values(&:size) },
            rows: slice.map do |attendance|
              {
                course_id: attendance.course_id,
                course_seq: attendance.course.seq,
                date: attendance.course.start_date&.iso8601,
                student_id: attendance.klass_student.student_id,
                student: attendance.klass_student.student.identity_label,
                status: attendance.status,
                status_label: McpApi::AttendanceStatuses.label(attendance.status)
              }
            end
          }

          McpApi::Presenter.payload(context, data, pagination:)
        end
      end
    end
  end
end
