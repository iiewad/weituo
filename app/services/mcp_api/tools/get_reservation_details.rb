module McpApi
  module Tools
    class GetReservationDetails < Base
      tool_name "get_reservation_details"
      title "预留明细"
      description "以统计学期的下一学期为目标，分页列出预留学员明细：目标年级/科目/班型/教师、来源班和待分班/已生成状态。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "源学期 id 或 current；不传使用当前学期" },
          status: { type: "string", enum: %w[pending generated all], description: "待分班 / 已生成 / 全部，默认 all" },
          grade_id: { type: "integer", description: "目标年级 id" },
          subject_id: { type: "integer", description: "科目 id" },
          teacher_id: { type: "integer", description: "教师 id" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, status: nil, grade_id: nil, subject_id: nil, teacher_id: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_reservations, message: "无权限查看预留表")
          source = context.require_semester!
          target = source.related_next_semester
          raise McpApi::Error.new("当前学期没有下学期，无法查看预留", code: "no_next_semester") unless target

          status = status.to_s
          status = "all" unless %w[pending generated all].include?(status)
          scope = context.access.visible_reservations.where(semester_id: target.id)
          scope = scope.pending if status == "pending"
          scope = scope.generated if status == "generated"
          scope = scope.where(grade_id: context.grade_in_scope!(grade_id).id) if grade_id.present?
          scope = scope.where(subject_id: context.subject_in_scope!(subject_id).id) if subject_id.present?
          if teacher_id.present?
            teacher = context.campuse.teachers.find_by(id: teacher_id)
            raise McpApi::Error.new("教师不存在或不属于当前校区") unless teacher

            scope = scope.where(teacher_id: teacher.id)
          end

          rows = scope.includes(:student, :grade, :subject, :teacher, :source_semester_klass, :semester_klass)
            .order(created_at: :desc).to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)

          data = {
            source_semester: context.semester_hash(source),
            target_semester: context.semester_hash(target),
            status:,
            summary: {
              total: rows.size,
              pending: rows.count { |row| row.semester_klass_id.nil? },
              generated: rows.count { |row| row.semester_klass_id.present? }
            },
            rows: slice.map do |reservation|
              {
                reservation_id: reservation.id,
                student_id: reservation.student_id,
                student: reservation.student.identity_label,
                source_klass: reservation.source_semester_klass&.name,
                grade_id: reservation.grade_id,
                grade: reservation.grade&.name,
                subject_id: reservation.subject_id,
                subject: reservation.subject&.name,
                genre: reservation.genre,
                genre_label: SemesterKlass::GENRE_MAP_REVERSE[reservation.genre],
                teacher: reservation.teacher&.name,
                status: reservation.generated? ? "generated" : "pending",
                paid: reservation.paid,
                payment_status: reservation.paid.nil? ? "unmarked" : (reservation.paid? ? "paid" : "unpaid"),
                semester_klass_id: reservation.semester_klass_id,
                created_at: reservation.created_at.iso8601
              }
            end
          }

          McpApi::Presenter.payload(
            context, data,
            filters: { status:, grade_id:, subject_id:, teacher_id: },
            pagination:
          )
        end
      end
    end
  end
end
