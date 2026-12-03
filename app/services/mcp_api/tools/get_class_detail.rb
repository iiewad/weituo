module McpApi
  module Tools
    class GetClassDetail < Base
      tool_name "get_class_detail"
      title "班级详情"
      description "返回班级信息、课次列表（日期/是否开课）和在班名单（姓名 + 报名状态），名单分页。"
      input_schema(
        properties: {
          semester_klass_id: { type: "integer", description: "班级 id" },
          page: { type: "integer", description: "名单页码，默认 1" },
          per_page: { type: "integer", description: "名单每页条数，默认 50，最大 100" }
        },
        required: [ "semester_klass_id" ]
      )

      class << self
        def execute(context, semester_klass_id:, page: nil, per_page: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看班级")
          klass = context.campuse.semester_klasses
            .where(grade_id: context.allowed_grade_ids)
            .includes(:grade, :subject, :teacher)
            .find_by(id: semester_klass_id)
          raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

          roster = KlassStudent.active
            .where(semester_klass_id: klass.id, status: %w[in out transfer])
            .joins(:student)
            .includes(:student, :transfer_source_klass)
            .order("klass_students.status ASC, students.name ASC")
          slice, pagination = McpApi::Presenter.paginate(roster.to_a, page:, per_page: per_page || 50)
          counts = KlassStudent.active.where(semester_klass_id: klass.id).group(:status).count
            .transform_keys { |key| KlassStudent.statuses.key(key) || key.to_s }

          data = {
            semester_klass: {
              semester_klass_id: klass.id, name: klass.name,
              semester: context.semester_hash(klass.semester),
              grade: klass.grade&.name, subject: klass.subject&.name,
              teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              phase: klass.phase, phase_label: SemesterKlass::PHASE_PREFIX[klass.phase]
            },
            counts: {
              active: counts["in"].to_i,
              out: counts["out"].to_i,
              transfer: counts["transfer"].to_i,
              total: counts.values.sum
            },
            courses: klass.courses.order(:seq).map do |course|
              { course_id: course.id, seq: course.seq, start_date: course.start_date&.iso8601, started: course.start_date.present? }
            end,
            roster: slice.map do |row|
              {
                student_id: row.student_id, name: row.student.identity_label,
                status: row.status, transfer_in_seq: row.transfer_in_seq,
                transfer_source_klass: row.transfer_source_klass&.name
              }
            end
          }

          McpApi::Presenter.payload(context, data, pagination:)
        end
      end
    end
  end
end
