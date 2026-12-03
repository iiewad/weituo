module McpApi
  module Tools
    class ListCourses < Base
      tool_name "list_courses"
      title "课次列表"
      description "按学期列出课次，可按班级/年级/科目/教师/开课日期筛选，返回课次日期、开课状态、在班人数和考勤汇总。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          semester_klass_id: { type: "integer", description: "限定班级 id" },
          grade_id: { type: "integer", description: "限定年级 id" },
          subject_id: { type: "integer", description: "限定科目 id" },
          teacher_id: { type: "integer", description: "限定教师 id" },
          date_from: { type: "string", description: "开课日期起（YYYY-MM-DD）" },
          date_to: { type: "string", description: "开课日期止（YYYY-MM-DD）" },
          started: { type: "string", enum: %w[all yes no], description: "是否已开课；默认 all" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 50，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, semester_klass_id: nil, grade_id: nil, subject_id: nil, teacher_id: nil,
                    date_from: nil, date_to: nil, started: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看课次")
          semester = context.require_semester!
          started = started.to_s
          started = "all" unless %w[all yes no].include?(started)

          scope = Course
            .joins(semester_klass: [ :grade, :subject, :teacher ])
            .where(semester_klasses: {
              campuse_id: context.campuse.id, semester_id: semester.id, grade_id: context.allowed_grade_ids
            })
            .includes(semester_klass: [ :grade, :subject, :teacher ])
            .order("courses.start_date ASC, courses.seq ASC")

          if semester_klass_id.present?
            klass = context.campuse.semester_klasses
              .where(semester_id: semester.id, grade_id: context.allowed_grade_ids)
              .find_by(id: semester_klass_id)
            raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

            scope = scope.where(semester_klass_id: klass.id)
          end
          if grade_id.present?
            scope = scope.where(semester_klasses: { grade_id: context.grade_in_scope!(grade_id).id })
          end
          if subject_id.present?
            scope = scope.where(semester_klasses: { subject_id: context.subject_in_scope!(subject_id).id })
          end
          if teacher_id.present?
            teacher = context.campuse.teachers.find_by(id: teacher_id)
            raise McpApi::Error.new("教师不存在或不属于当前校区") unless teacher

            scope = scope.where(semester_klasses: { teacher_id: teacher.id })
          end
          scope = scope.where("courses.start_date >= ?", parse_date!(date_from, "date_from")) if date_from.present?
          scope = scope.where("courses.start_date <= ?", parse_date!(date_to, "date_to")) if date_to.present?
          scope = scope.where.not(start_date: nil) if started == "yes"
          scope = scope.where(start_date: nil) if started == "no"

          slice, pagination = McpApi::Presenter.paginate_scope(scope, page:, per_page: per_page || 50)
          ids = slice.map(&:id)
          attendance_counts = Attendance.where(course_id: ids).group(:course_id, :status).count
          active_counts = KlassStudent.active
            .where(semester_klass_id: slice.map(&:semester_klass_id).uniq, status: "in")
            .group(:semester_klass_id).count

          rows = slice.map do |course|
            klass = course.semester_klass
            counts = McpApi::AttendanceStatuses.normalize(
              attendance_counts.select { |(course_id, _), _| course_id == course.id }
                .transform_keys { |(_, status)| status }
            )
            total = counts.values.sum
            attended = counts["normal"].to_i + counts["filled"].to_i

            {
              course_id: course.id, course_seq: course.seq,
              date: course.start_date&.iso8601, started: course.start_date.present?,
              semester_klass_id: klass.id, class_name: klass.name,
              grade: klass.grade&.name, subject: klass.subject&.name, teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase],
              active_student_count: active_counts[klass.id].to_i,
              attendance: {
                counts:, total:, attended:,
                attendance_rate: McpApi::Presenter.rate(attended, total)
              }
            }
          end

          McpApi::Presenter.payload(
            context,
            { course_count: pagination[:total], rows: },
            filters: {
              semester_klass_id:, grade_id:, subject_id:, teacher_id:,
              date_from:, date_to:, started:
            },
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
