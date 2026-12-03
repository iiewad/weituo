module McpApi
  module Tools
    class ListClasses < Base
      tool_name "list_classes"
      title "班级列表"
      description "列出当前/指定学期的班级，含教师、阶段、归属管理人、在班人数、课次进度和预留率，可按年级/科目/教师/班型/阶段/关键词筛选。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_id: { type: "integer", description: "限定年级 id" },
          subject_id: { type: "integer", description: "限定科目 id" },
          teacher_id: { type: "integer", description: "限定教师 id" },
          genre: { type: "string", enum: SemesterKlass::GENRE_MAP.values, description: "班型代码：TG/JY/XZ/XQ/CC" },
          phase: { type: "integer", enum: [ 1, 2 ], description: "阶段：1 一期 / 2 二期" },
          keyword: { type: "string", description: "按年级 / 科目 / 教师姓名模糊搜索" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, grade_id: nil, subject_id: nil, teacher_id: nil, genre: nil, phase: nil, keyword: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看班级")
          semester = context.require_semester!

          scope = context.campuse.semester_klasses
            .where(semester_id: semester.id, grade_id: context.allowed_grade_ids)
            .joins(:grade, :subject, :teacher)
            .includes(:grade, :subject, :teacher, :grade_director)
            .order("grades.level ASC, subjects.name ASC, semester_klasses.phase ASC, semester_klasses.genre ASC, semester_klasses.seq ASC")

          if grade_id.present?
            scope = scope.where(grade_id: context.grade_in_scope!(grade_id).id)
          end
          if subject_id.present?
            scope = scope.where(subject_id: context.subject_in_scope!(subject_id).id)
          end
          if teacher_id.present?
            teacher = context.campuse.teachers.find_by(id: teacher_id)
            raise McpApi::Error.new("教师不存在或不属于当前校区") unless teacher

            scope = scope.where(teacher_id: teacher.id)
          end
          if genre.present?
            raise McpApi::Error.new("班型不存在，可选值：#{SemesterKlass::GENRE_MAP.values.join("/")}") unless SemesterKlass::GENRE_MAP_REVERSE.key?(genre.to_s)

            scope = scope.where(genre: genre.to_s)
          end
          if phase.present?
            raise McpApi::Error.new("阶段只能是 1 或 2") unless %w[1 2].include?(phase.to_s)

            scope = scope.where(phase: phase.to_i)
          end
          if keyword.present?
            pattern = "%#{Student.sanitize_sql_like(keyword.to_s.strip)}%"
            scope = scope.where(
              "grades.name LIKE :pattern OR subjects.name LIKE :pattern OR teachers.name LIKE :pattern",
              pattern:
            )
          end

          klasses = scope.to_a
          slice, pagination = McpApi::Presenter.paginate(klasses, page:, per_page:)
          ids = slice.map(&:id)
          active_counts = KlassStudent.active.where(semester_klass_id: ids, status: "in").group(:semester_klass_id).count
          course_counts = Course.where(semester_klass_id: ids).group(:semester_klass_id).count
          started_counts = Course.where(semester_klass_id: ids).where.not(start_date: nil).group(:semester_klass_id).count
          reserve_rows = ids.empty? ? {} : StatementReport.new(
            slice, campuse: context.campuse,
            reserve_min_attendances: context.campuse.reserve_min_attendances,
            include_rosters: false
          ).rows.index_by { |row| row.semester_klass.id }

          rows = slice.map do |klass|
            reserve = reserve_rows[klass.id]
            total_courses = course_counts[klass.id].to_i
            started_courses = started_counts[klass.id].to_i
            {
              semester_klass_id: klass.id, name: klass.name,
              grade_id: klass.grade_id, grade: klass.grade.name,
              subject_id: klass.subject_id, subject: klass.subject.name,
              teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase],
              owner: klass.grade_director&.name,
              active_count: active_counts[klass.id].to_i,
              course_total: total_courses, course_started: started_courses,
              unstarted_course_count: total_courses - started_courses,
              course_progress: McpApi::Presenter.rate(started_courses, total_courses),
              reserve_count: reserve&.reserve_count.to_i,
              reserve_rate: reserve&.reserve_rate || 0.0
            }
          end

          McpApi::Presenter.payload(
            context,
            { class_count: klasses.size, rows: },
            filters: { grade_id:, subject_id:, teacher_id:, genre:, phase:, keyword: keyword.presence },
            pagination:
          )
        end
      end
    end
  end
end
