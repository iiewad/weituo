module McpApi
  module Tools
    class GetTeacherDetail < Base
      tool_name "get_teacher_detail"
      title "教师详情"
      description "返回教师科目、当前学期班级、去重学员数、课次进度和课次日期。适合回答「某老师这学期带哪些班、上了多少课」。"
      input_schema(
        properties: {
          teacher_id: { type: "integer", description: "教师 id" },
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" }
        },
        required: [ "teacher_id" ]
      )

      class << self
        def execute(context, teacher_id:, **)
          context.require_capability!(:manage_teachers, message: "无权限查看教师")
          teacher = context.campuse.teachers.includes(:subject).find_by(id: teacher_id)
          raise McpApi::Error.new("教师不存在或无权访问", code: "not_found") unless teacher
          semester = context.require_semester!

          klasses = context.campuse.semester_klasses
            .where(semester_id: semester.id, teacher_id: teacher.id)
            .joins(:grade, :subject)
            .includes(:grade, :subject, :courses)
            .order("grades.level ASC, subjects.name ASC, semester_klasses.phase ASC, semester_klasses.seq ASC")
            .to_a
          active_pairs = KlassStudent.active
            .where(semester_klass_id: klasses.map(&:id), status: "in")
            .pluck(:semester_klass_id, :student_id)
          active_counts = active_pairs.group_by(&:first).transform_values { |pairs| pairs.map(&:last).uniq.size }

          classes = klasses.map do |klass|
            total = klass.courses.size
            started = klass.courses.count(&:started?)
            {
              semester_klass_id: klass.id, name: klass.name,
              grade: klass.grade&.name, subject: klass.subject&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase],
              active_student_count: active_counts[klass.id].to_i,
              course_total: total, course_started: started,
              course_progress: McpApi::Presenter.rate(started, total)
            }
          end

          courses = klasses.flat_map do |klass|
            klass.courses.sort_by(&:seq).map do |course|
              {
                course_id: course.id, course_seq: course.seq,
                date: course.start_date&.iso8601, started: course.start_date.present?,
                semester_klass_id: klass.id, class_name: klass.name,
                grade: klass.grade&.name, subject: klass.subject&.name
              }
            end
          end.sort_by { |row| [ row[:date] || "9999-12-31", row[:class_name].to_s, row[:course_seq].to_i ] }

          total_courses = classes.sum { |row| row[:course_total] }
          started_courses = classes.sum { |row| row[:course_started] }

          data = {
            teacher: {
              teacher_id: teacher.id, name: teacher.name,
              subject_id: teacher.subject_id, subject: teacher.subject&.name,
              archived: teacher.archived_at.present?
            },
            semester: context.semester_hash(semester),
            summary: {
              class_count: classes.size,
              active_student_count: active_pairs.map(&:last).uniq.size,
              course_total: total_courses, course_started: started_courses,
              course_progress: McpApi::Presenter.rate(started_courses, total_courses)
            },
            classes:,
            courses:
          }

          McpApi::Presenter.payload(context, data)
        end
      end
    end
  end
end
