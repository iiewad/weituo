module McpApi
  module Tools
    class GetClassAttendance < Base
      tool_name "get_class_attendance"
      title "班级考勤明细"
      description "返回班级课次、每个学员在各课次的考勤状态（矩阵）、班级与课次出勤汇总、跨班补课记录。按学员分页，适合回答「这个班每节课谁缺课」「某学员在本班的出勤」。"
      input_schema(
        properties: {
          semester_klass_id: { type: "integer", description: "班级 id" },
          course_id: { type: "integer", description: "只看某个课次；不传看整班" },
          student_id: { type: "integer", description: "只看某个学员；不传看全班" },
          page: { type: "integer", description: "学员页码，默认 1" },
          per_page: { type: "integer", description: "每页学员数，默认 30，最大 100" }
        },
        required: [ "semester_klass_id" ]
      )

      class << self
        def execute(context, semester_klass_id:, course_id: nil, student_id: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          klass = find_klass(context, semester_klass_id)

          courses = klass.courses.order(:seq).to_a
          if course_id.present?
            course = courses.find { |item| item.id == course_id.to_i }
            raise McpApi::Error.new("课次不存在或不属于该班级", code: "not_found") unless course

            courses = [ course ]
          end
          course_ids = courses.map(&:id)

          class_rows = KlassStudent.active
            .where(semester_klass_id: klass.id)
            .joins(:student)
            .includes(:student)
            .order("klass_students.status ASC, students.name ASC")
            .to_a
          roster = student_id.present? ? class_rows.select { |row| row.student_id == student_id.to_i } : class_rows
          attendance_map = Attendance
            .where(course_id: course_ids, klass_student_id: class_rows.map(&:id))
            .index_by { |attendance| [ attendance.course_id, attendance.klass_student_id ] }
          external_makeups = MakeupAttendance
            .where(source_course_id: course_ids, student_id: class_rows.map(&:student_id))
            .pluck(:source_course_id, :student_id)
            .to_h { |source_course_id, student_id| [ [ source_course_id, student_id ], true ] }

          slice, pagination = McpApi::Presenter.paginate(roster, page:, per_page: per_page || 30)

          data = {
            semester_klass: class_hash(klass),
            summary: summary(class_rows, attendance_map, courses),
            courses: courses.map { |course| course_row(course, class_rows, attendance_map) },
            students: slice.map { |row| student_row(row, courses, attendance_map, external_makeups) },
            makeup_attendances: makeup_rows(klass, course_ids, student_id)
          }

          McpApi::Presenter.payload(context, data, pagination:)
        end

        private
          def find_klass(context, semester_klass_id)
            context.campuse.semester_klasses
              .where(grade_id: context.allowed_grade_ids)
              .includes(:grade, :subject, :teacher, :grade_director)
              .find_by(id: semester_klass_id) ||
              raise(McpApi::Error.new("班级不存在或无权访问", code: "not_found"))
          end

          def class_hash(klass)
            {
              semester_klass_id: klass.id, name: klass.name,
              grade: klass.grade&.name, subject: klass.subject&.name,
              teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase],
              owner: klass.grade_director&.name
            }
          end

          def summary(rows, attendance_map, courses)
            counts = Hash.new(0)
            rows.each do |row|
              courses.each do |course|
                status = attendance_map[[ course.id, row.id ]]&.status
                counts[status] += 1 if status
              end
            end
            total = counts.values.sum
            attended = counts["normal"].to_i + counts["filled"].to_i

            {
              active_count: rows.count { |row| row.status == "in" },
              out_count: rows.count { |row| row.status == "out" },
              transfer_count: rows.count { |row| row.status == "transfer" },
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total)
            }
          end

          def course_row(course, rows, attendance_map)
            counts = Hash.new(0)
            rows.each do |row|
              status = attendance_map[[ course.id, row.id ]]&.status
              counts[status] += 1 if status
            end
            total = counts.values.sum
            attended = counts["normal"].to_i + counts["filled"].to_i

            {
              course_id: course.id, course_seq: course.seq,
              date: course.start_date&.iso8601, started: course.start_date.present?,
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total)
            }
          end

          def student_row(row, courses, attendance_map, external_makeups)
            counts = Hash.new(0)
            statuses = courses.map do |course|
              status = attendance_map[[ course.id, row.id ]]&.status
              counts[status] += 1 if status
              {
                course_id: course.id, course_seq: course.seq,
                status:,
                status_label: status && McpApi::AttendanceStatuses.label(status),
                external_makeup: external_makeups.key?([ course.id, row.student_id ])
              }
            end
            total = counts.values.sum
            attended = counts["normal"].to_i + counts["filled"].to_i

            {
              student_id: row.student_id, name: row.student.identity_label,
              enrollment_status: row.status, transfer_in_seq: row.transfer_in_seq,
              counts:, total:, attended:,
              attendance_rate: McpApi::Presenter.rate(attended, total),
              statuses:
            }
          end

          def makeup_rows(klass, course_ids, student_id)
            scope = MakeupAttendance
              .where(semester_klass_id: klass.id, course_id: course_ids)
              .includes(:student, :course, :source_semester_klass)
            scope = scope.where(student_id: student_id) if student_id.present?

            scope.to_a.sort_by { |record| [ record.course.seq, record.student.name ] }.map do |record|
              {
                course_id: record.course_id, course_seq: record.course.seq,
                date: record.course.start_date&.iso8601,
                student_id: record.student_id, name: record.student.identity_label,
                source_klass: record.source_semester_klass&.name
              }
            end
          end
      end
    end
  end
end
