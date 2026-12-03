module McpApi
  module Tools
    class GetStudentAttendance < Base
      tool_name "get_student_attendance"
      title "学员出勤"
      description "按学期汇总一个学员的出勤状态、各班级出勤率与最近缺课记录。适合回答「这个学员出勤怎么样」。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" },
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "student_id" ]
      )

      class << self
        def execute(context, student_id:, page: nil, per_page: nil, **)
          context.require_capability!(:manage_students, message: "无权限查看学员")
          student = context.access.editable_students(Student).find_by(id: student_id)
          raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student
          semester = context.require_semester!

          rows = attendance_rows(context, student, semester)
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)
          summary = rows.reduce(Hash.new(0)) { |memo, row| row[:counts].each { |status, count| memo[status] += count }; memo }
          total = summary.values.sum

          data = {
            semester: context.semester_hash(semester),
            summary: {
              counts: summary,
              total:,
              attended: summary["normal"].to_i + summary["filled"].to_i,
              attendance_rate: McpApi::Presenter.rate(summary["normal"].to_i + summary["filled"].to_i, total)
            },
            classes: slice,
            recent_absences: recent_absences(context, student, semester)
          }

          McpApi::Presenter.payload(context, data, pagination:)
        end

        private
          def attendance_rows(context, student, semester)
            ids = KlassStudent.where(student_id: student.id).select(:id)
            counts = Attendance.where(klass_student_id: ids)
              .joins(klass_student: :semester_klass)
              .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id })
              .group("klass_students.semester_klass_id", "attendances.status").count

            class_ids = counts.keys.map(&:first).uniq
            klasses = SemesterKlass.where(id: class_ids).includes(:grade, :subject, :teacher).index_by(&:id)

            class_ids.filter_map do |class_id|
              klass = klasses[class_id]
              next unless klass

              row_counts = counts.select { |(id, _), _| id == class_id }
                .transform_keys { |(_, status)| McpApi::AttendanceStatuses.key(status) }
              total = row_counts.values.sum
              attended = row_counts["normal"].to_i + row_counts["filled"].to_i
              {
                semester_klass_id: klass.id, name: klass.name,
                grade: klass.grade&.name, subject: klass.subject&.name, teacher: klass.teacher&.name,
                counts: row_counts, total:, attended:,
                attendance_rate: McpApi::Presenter.rate(attended, total)
              }
            end
          end

          def recent_absences(context, student, semester)
            Attendance.joins(:course, klass_student: :semester_klass)
              .where(klass_students: { student_id: student.id })
              .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id })
              .where(status: %w[absent personal_leave sick_leave])
              .includes(:course, klass_student: { semester_klass: [ :grade, :subject ] })
              .order("courses.start_date DESC, courses.seq DESC")
              .limit(20)
              .map do |attendance|
                klass = attendance.klass_student.semester_klass
                {
                  course_seq: attendance.course.seq,
                  date: attendance.course.start_date&.iso8601,
                  class_name: klass.name,
                  subject: klass.subject&.name,
                  status: attendance.status
                }
              end
          end
      end
    end
  end
end
