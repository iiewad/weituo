module McpApi
  module Tools
    class GetClassReservations < Base
      tool_name "get_class_reservations"
      title "班级预留报表"
      description "按班级列出统计学期在班人数、实际预留人数、未预留人数与预留率，可按年级/科目/教师/班型筛选。班主任直接用 get_unreserved_students 查未预留名单。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_id: { type: "integer", description: "限定年级 id" },
          subject_id: { type: "integer", description: "限定科目 id" },
          teacher_id: { type: "integer", description: "限定教师 id" },
          genre: { type: "string", enum: SemesterKlass::GENRE_MAP.values, description: "班型代码：TG/JY/XZ/XQ/CC" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, grade_id: nil, subject_id: nil, teacher_id: nil, genre: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_reports, message: "无权限查看统计报表")
          semester = context.require_semester!

          scope = context.campuse.semester_klasses
            .where(semester_id: semester.id, grade_id: context.allowed_grade_ids)
            .joins(:grade, :subject)
            .includes(:teacher)
            .order("grades.level ASC, subjects.name ASC, semester_klasses.genre ASC, semester_klasses.seq ASC")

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

          report = StatementReport.new(
            scope, campuse: context.campuse,
            reserve_min_attendances: context.campuse.reserve_min_attendances,
            include_rosters: false
          )

          rows = report.rows.map do |row|
            klass = row.semester_klass
            {
              semester_klass_id: klass.id,
              name: klass.name,
              grade_id: klass.grade_id,
              grade: klass.grade.name,
              subject_id: klass.subject_id,
              subject: klass.subject.name,
              teacher: klass.teacher&.name,
              genre: klass.genre,
              genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              active_count: row.active_count,
              reserve_count: row.reserve_count,
              unreserved_count: row.unreserved_count,
              reserve_rate: row.reserve_rate
            }
          end

          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          McpApi::Presenter.payload(
            context,
            { semester: context.semester_hash(semester), summary: report.summary, rows: slice },
            filters: { grade_id:, subject_id:, teacher_id:, genre: },
            pagination:
          )
        end
      end
    end
  end
end
