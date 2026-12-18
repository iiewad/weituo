module McpApi
  module Tools
    class GetReservationPipeline < Base
      tool_name "get_reservation_pipeline"
      title "预留表管道"
      description "以统计学期的下一学期为目标，按年级/科目/班型/教师汇总待分班（pending）与已进班（generated）的预留人数。用于看下学期生源管道与待分班工作量。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "源学期 id 或 current；不传使用当前学期" },
          status: { type: "string", enum: %w[pending generated all], description: "只看待分班 / 已进班（generated）/ 全部，默认 all" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_reservations, message: "无权限查看预留表")
          source = context.require_semester!
          target = source.related_next_semester
          raise McpApi::Error.new("当前学期没有下学期，无法查看预留表", code: "no_next_semester") unless target

          status = status.to_s
          status = "all" unless %w[pending generated all].include?(status)

          scope = context.access.visible_reservations.where(semester_id: target.id)
          scope = scope.pending if status == "pending"
          scope = scope.generated if status == "generated"

          records = scope.pluck(:grade_id, :subject_id, :genre, :teacher_id, :semester_klass_id)
          groups = records.group_by { |grade_id, subject_id, genre, teacher_id, _| [ grade_id, subject_id, genre, teacher_id ] }

          grade_ids = groups.keys.map(&:first).uniq
          subject_ids = groups.keys.map { |key| key[1] }.uniq
          teacher_ids = groups.keys.map { |key| key[3] }.compact.uniq
          grades = context.campuse.grades.where(id: grade_ids).index_by(&:id)
          subjects = context.campuse.subjects.where(id: subject_ids).index_by(&:id)
          teachers = context.campuse.teachers.where(id: teacher_ids).index_by(&:id)

          rows = groups.map do |(grade_id, subject_id, genre, teacher_id), values|
            pending_count = values.count { |value| value[4].nil? }
            generated_count = values.size - pending_count
            {
              grade_id:,
              grade: grades[grade_id]&.name,
              subject_id:,
              subject: subjects[subject_id]&.name,
              genre:,
              genre_label: SemesterKlass::GENRE_MAP_REVERSE[genre],
              teacher_id:,
              teacher: teachers[teacher_id]&.name,
              pending_count:,
              generated_count:,
              total_count: values.size
            }
          end

          rows = rows.sort_by do |row|
            [ grades[row[:grade_id]]&.level || 999, row[:subject].to_s, row[:genre].to_s, row[:teacher].to_s ]
          end

          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            source_semester: context.semester_hash(source),
            target_semester: context.semester_hash(target),
            status:,
            summary: {
              total_count: records.size,
              pending_count: records.count { |value| value[4].nil? },
              generated_count: records.count { |value| value[4].present? },
              group_count: rows.size
            },
            rows: slice
          }

          McpApi::Presenter.payload(
            context, data,
            semester: source,
            filters: { status: },
            pagination:
          )
        end
      end
    end
  end
end
