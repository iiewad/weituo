module McpApi
  module Tools
    class GetStudentSchedule < Base
      tool_name "get_student_schedule"
      title "学员课表"
      description "按学期列出学员每个班级的课次（日期、是否开课）与考勤状态，并列出跨班补课记录。适合回答「这个学员这学期上哪些课」「最近一次课是什么时候」。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" },
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          page: { type: "integer", description: "课次页码，默认 1" },
          per_page: { type: "integer", description: "每页课次数，默认 50，最大 100" }
        },
        required: [ "student_id" ]
      )

      class << self
        def execute(context, student_id:, page: nil, per_page: nil, **)
          context.require_capability!(:manage_students, message: "无权限查看学员")
          student = context.access.editable_students(Student)
            .includes(:grade, :day_school)
            .find_by(id: student_id)
          raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student
          semester = context.require_semester!

          enrollments = KlassStudent.active
            .where(student_id: student.id)
            .joins(:semester_klass)
            .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id })
            .includes(semester_klass: [ :grade, :subject, :teacher, :courses ])
            .to_a
          attendances = Attendance.where(klass_student_id: enrollments.map(&:id)).index_by(&:course_id)

          rows = enrollments.flat_map { |enrollment| course_rows(enrollment, attendances) }
          rows.sort_by! { |row| [ row[:date] || "9999-12-31", row[:class_name].to_s, row[:course_seq].to_i ] }

          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page: per_page || 50)
          counts = rows.each_with_object(Hash.new(0)) do |row, memo|
            memo[row[:status]] += 1 if row[:status]
          end
          total = counts.values.sum
          attended = counts["normal"].to_i + counts["filled"].to_i

          data = {
            student: {
              student_id: student.id, name: student.identity_label,
              grade: student.grade&.name, day_school: student.day_school&.name
            },
            semester: context.semester_hash(semester),
            summary: {
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total)
            },
            rows: slice,
            makeup_attendances: makeup_rows(context, student, semester)
          }

          McpApi::Presenter.payload(context, data, pagination:)
        end

        private
          def course_rows(enrollment, attendances)
            klass = enrollment.semester_klass
            klass.courses.map do |course|
              attendance = attendances[course.id]
              {
                semester_klass_id: klass.id, class_name: klass.name,
                grade: klass.grade&.name, subject: klass.subject&.name,
                teacher: klass.teacher&.name,
                genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
                enrollment_status: enrollment.status,
                course_id: course.id, course_seq: course.seq,
                date: course.start_date&.iso8601, started: course.start_date.present?,
                status: attendance&.status,
                status_label: attendance && McpApi::AttendanceStatuses.label(attendance.status)
              }
            end
          end

          def makeup_rows(context, student, semester)
            MakeupAttendance
              .where(student_id: student.id)
              .joins(course: :semester_klass)
              .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id })
              .includes(:course, :semester_klass, :source_semester_klass)
              .to_a
              .sort_by { |record| [ record.course.start_date || Date.new(9999, 1, 1), record.course.seq ] }
              .map do |record|
                {
                  semester_klass_id: record.semester_klass_id,
                  class_name: record.semester_klass.name,
                  course_id: record.course_id, course_seq: record.course.seq,
                  date: record.course.start_date&.iso8601,
                  source_klass: record.source_semester_klass&.name,
                  source_course_seq: record.source_course&.seq
                }
              end
          end
      end
    end
  end
end
