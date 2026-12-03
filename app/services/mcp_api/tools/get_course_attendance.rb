module McpApi
  module Tools
    class GetCourseAttendance < Base
      tool_name "get_course_attendance"
      title "课次考勤"
      description "返回单个课次的班级信息、日期、考勤汇总、全班学员状态和跨班补课记录。适合回答「这节课谁缺课」「某课次考勤情况」。"
      input_schema(
        properties: {
          course_id: { type: "integer", description: "课次 id" }
        },
        required: [ "course_id" ]
      )

      class << self
        def execute(context, course_id:, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          course = Course
            .joins(:semester_klass)
            .where(semester_klasses: {
              campuse_id: context.campuse.id, grade_id: context.allowed_grade_ids
            })
            .includes(semester_klass: [ :grade, :subject, :teacher ])
            .find_by(id: course_id)
          raise McpApi::Error.new("课次不存在或无权访问", code: "not_found") unless course

          klass = course.semester_klass
          roster = KlassStudent.active
            .where(semester_klass_id: klass.id)
            .joins(:student)
            .includes(:student)
            .order("klass_students.status ASC, students.name ASC")
            .to_a
          attendance_map = Attendance
            .where(course_id: course.id, klass_student_id: roster.map(&:id))
            .index_by(&:klass_student_id)

          counts = Hash.new(0)
          rows = roster.map do |row|
            status = attendance_map[row.id]&.status
            counts[status] += 1 if status
            {
              student_id: row.student_id, name: row.student.identity_label,
              enrollment_status: row.status,
              status:, status_label: status && McpApi::AttendanceStatuses.label(status)
            }
          end
          total = counts.values.sum
          attended = counts["normal"].to_i + counts["filled"].to_i

          data = {
            course: {
              course_id: course.id, course_seq: course.seq,
              date: course.start_date&.iso8601, started: course.start_date.present?,
              semester_klass_id: klass.id, class_name: klass.name,
              grade: klass.grade&.name, subject: klass.subject&.name, teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase]
            },
            summary: {
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total)
            },
            rows:,
            makeup_attendances: makeup_rows(course)
          }

          McpApi::Presenter.payload(context, data)
        end

        private
          def makeup_rows(course)
            MakeupAttendance
              .where(course_id: course.id)
              .includes(:student, :source_course, :source_semester_klass)
              .to_a
              .sort_by { |record| record.student.name }
              .map do |record|
                {
                  student_id: record.student_id, name: record.student.identity_label,
                  source_klass: record.source_semester_klass&.name,
                  source_course_seq: record.source_course&.seq
                }
              end
          end
      end
    end
  end
end
