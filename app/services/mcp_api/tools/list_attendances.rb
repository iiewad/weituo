module McpApi
  module Tools
    class ListAttendances < Base
      tool_name "list_attendances"
      title "考勤明细"
      description "按学期查询考勤明细，可按班级/课次/学员/状态/开课日期筛选，返回学员、课次、状态与汇总。适合回答「某天谁缺课」「某学员这学期请了几次假」。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          semester_klass_id: { type: "integer", description: "限定班级 id" },
          course_id: { type: "integer", description: "限定课次 id" },
          student_id: { type: "integer", description: "限定学员 id" },
          status: {
            type: "string", enum: Attendance.statuses.keys,
            description: "考勤状态：normal / absent / personal_leave / sick_leave / filled / quit / transfer / transfer_in"
          },
          date_from: { type: "string", description: "开课日期起（YYYY-MM-DD）" },
          date_to: { type: "string", description: "开课日期止（YYYY-MM-DD）" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 50，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, semester_klass_id: nil, course_id: nil, student_id: nil, status: nil,
                    date_from: nil, date_to: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          semester = context.require_semester!
          status = status.to_s
          if status.present? && !Attendance.statuses.key?(status)
            raise McpApi::Error.new("考勤状态不存在，可选值：#{Attendance.statuses.keys.join("/")}")
          end

          scope = Attendance
            .joins(:klass_student, course: :semester_klass)
            .where(semester_klasses: {
              campuse_id: context.campuse.id, semester_id: semester.id, grade_id: context.allowed_grade_ids
            })
            .includes(:course, klass_student: [ :student, { semester_klass: [ :grade, :subject ] } ])
            .order("courses.start_date DESC, courses.seq DESC, klass_students.id ASC")

          if semester_klass_id.present?
            klass = context.campuse.semester_klasses
              .where(semester_id: semester.id, grade_id: context.allowed_grade_ids)
              .find_by(id: semester_klass_id)
            raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

            scope = scope.where(klass_students: { semester_klass_id: klass.id })
          end
          if course_id.present?
            course = Course
              .joins(:semester_klass)
              .where(semester_klasses: {
                campuse_id: context.campuse.id, semester_id: semester.id, grade_id: context.allowed_grade_ids
              })
              .find_by(id: course_id)
            raise McpApi::Error.new("课次不存在或无权访问", code: "not_found") unless course

            scope = scope.where(course_id: course.id)
          end
          if student_id.present?
            student = context.access.editable_students(Student).find_by(id: student_id)
            raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student

            scope = scope.where(klass_students: { student_id: student.id })
          end
          scope = scope.where(status: Attendance.statuses[status]) if status.present?
          scope = scope.where("courses.start_date >= ?", parse_date!(date_from, "date_from")) if date_from.present?
          scope = scope.where("courses.start_date <= ?", parse_date!(date_to, "date_to")) if date_to.present?

          counts = McpApi::AttendanceStatuses.normalize(scope.unscope(:order).group(:status).count)
          total = counts.values.sum
          attended = counts["normal"].to_i + counts["filled"].to_i
          slice, pagination = McpApi::Presenter.paginate_scope(scope, page:, per_page: per_page || 50)

          data = {
            summary: {
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total)
            },
            rows: slice.map do |attendance|
              klass = attendance.klass_student.semester_klass
              {
                date: attendance.course.start_date&.iso8601,
                course_id: attendance.course_id, course_seq: attendance.course.seq,
                semester_klass_id: klass.id, class_name: klass.name,
                grade: klass.grade&.name, subject: klass.subject&.name,
                student_id: attendance.klass_student.student_id,
                student: attendance.klass_student.student.identity_label,
                status: attendance.status,
                status_label: McpApi::AttendanceStatuses.label(attendance.status)
              }
            end
          }

          McpApi::Presenter.payload(
            context,
            data,
            filters: { semester_klass_id:, course_id:, student_id:, status: status.presence, date_from:, date_to: },
            pagination:
          )
        end

        private
          def parse_date!(value, name)
            Date.iso8601(value.to_s)
          rescue Date::Error
            raise McpApi::Error.new("#{name} 日期格式应为 YYYY-MM-DD")
          end
      end
    end
  end
end
