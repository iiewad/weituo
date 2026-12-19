module McpApi
  module Tools
    class GetStudentCommunications < Base
      tool_name "get_student_communications"
      title "学员家校沟通记录"
      description "返回单个学员最近若干条家校沟通记录、最近评价与预警状态、评价和沟通方式分布。只读，不返回监护人联系方式。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" },
          limit: { type: "integer", description: "最多返回的沟通条数，默认 20，最大 50" }
        },
        required: [ "student_id" ]
      )

      class << self
        def execute(context, student_id:, limit: nil, **)
          context.require_capability!(:view_communication_ledger, message: "无权限查看家校沟通")
          student = context.access.editable_students(Student).includes(:grade, :day_school).find_by(id: student_id)
          raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student

          scope = student.communication_notes.home_school.recent
            .includes(:semester, :author, exam_record: :exam)
          notes = scope.limit(limit_value(limit)).to_a
          latest = notes.first
          summary_scope = scope.unscope(:order)
          score_counts = summary_scope.group(:score).count
          channel_counts = summary_scope.group(:channel).count

          data = {
            student: {
              student_id: student.id, name: student.identity_label,
              grade_id: student.grade_id, grade: student.grade&.name,
              day_school: student.day_school&.name
            },
            summary: {
              total: summary_scope.count,
              warning: summary_scope.where(score: 1..CommunicationNote::WARNING_SCORE_MAX).count,
              latest_score: latest&.score,
              latest_score_label: latest&.score_label,
              latest_warning: latest&.warning?,
              latest_happened_at: latest&.happened_at&.iso8601,
              by_score: CommunicationNote::SCORES.keys.index_with { |key| score_counts[key] || 0 },
              by_channel: CommunicationNote::CHANNELS.keys.index_with { |key| channel_counts[key] || 0 }
            },
            notes: notes.map { |note| McpApi::CommunicationNotePresenter.row(note, student:) }
          }

          McpApi::Presenter.payload(context, data, semester: nil, filters: { student_id:, limit: limit_value(limit) })
        end

        private
          def limit_value(limit)
            value = limit.to_i
            return 20 if value <= 0

            [ value, 50 ].min
          end
      end
    end
  end
end
