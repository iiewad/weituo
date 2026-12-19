module McpApi
  module Tools
    class ListCommunicationNotes < Base
      tool_name "list_communication_notes"
      title "家校沟通记录"
      description "按学员、年级、沟通方式、评价、预警和日期筛选家校沟通记录，返回三段沟通内容、评价、记录人与关联考试成绩。只读，不返回监护人联系方式。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" },
          name: { type: "string", description: "学员姓名模糊搜索" },
          grade_ids: { type: "array", items: { type: "integer" }, description: "限定年级 id" },
          channel: { type: "string", enum: CommunicationNote::CHANNELS.keys, description: "沟通方式" },
          score: { type: "integer", enum: CommunicationNote::SCORES.keys, description: "评价档位 0-5（0 表示不需要预警）" },
          warning_only: { type: "boolean", description: "只看最近一次评价为 1 / 2 档的预警学员" },
          semester_id: { type: [ "integer", "string" ], description: "记录所属学期 id 或 current；不传不限学期" },
          from_date: { type: "string", description: "沟通时间起（YYYY-MM-DD）" },
          to_date: { type: "string", description: "沟通时间止（YYYY-MM-DD）" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, student_id: nil, name: nil, grade_ids: nil, channel: nil, score: nil,
                    warning_only: nil, semester_id: nil, from_date: nil, to_date: nil,
                    page: nil, per_page: nil, **)
          context.require_capability!(:view_communication_ledger, message: "无权限查看家校沟通")
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)

          student_scope = context.access.editable_students(Student)
          student_scope = student_scope.where(grade_id: effective_grades) if effective_grades.any?
          student_scope = student_scope.where(id: student_id) if student_id.present?
          if name.present?
            pattern = "%#{Student.sanitize_sql_like(name.to_s.strip)}%"
            student_scope = student_scope.where("students.name LIKE ?", pattern)
          end

          scope = CommunicationNote.home_school.where(
            campuse_id: context.campuse.id, student_id: student_scope.select(:id)
          )
          if channel.present?
            channel = channel.to_s
            raise McpApi::Error.new("不支持的沟通方式") unless CommunicationNote::CHANNELS.key?(channel)

            scope = scope.where(channel:)
          end
          unless score.nil?
            value = score.to_i
            raise McpApi::Error.new("评价需为 0-5 档") unless CommunicationNote::SCORES.key?(value)

            scope = scope.where(score: value)
          end
          scope = scope.where(score: 1..CommunicationNote::WARNING_SCORE_MAX) if warning_only
          scope = filter_semester(scope, context, semester_id) if semester_id.present?
          scope = scope.where("happened_at >= ?", parse_date(from_date).beginning_of_day) if from_date.present?
          scope = scope.where("happened_at <= ?", parse_date(to_date).end_of_day) if to_date.present?

          scope = scope.includes(:semester, :author, student: :grade, exam_record: :exam).recent
          summary_scope = scope.unscope(:order)
          total = summary_scope.count
          score_counts = summary_scope.group(:score).count
          channel_counts = summary_scope.group(:channel).count
          slice, pagination = McpApi::Presenter.paginate_scope(scope, page:, per_page:)

          data = {
            summary: {
              total:,
              warning: summary_scope.where(score: 1..CommunicationNote::WARNING_SCORE_MAX).count,
              by_score: CommunicationNote::SCORES.keys.index_with { |key| score_counts[key] || 0 },
              by_channel: CommunicationNote::CHANNELS.keys.index_with { |key| channel_counts[key] || 0 }
            },
            rows: slice.map { |note| McpApi::CommunicationNotePresenter.row(note) }
          }

          McpApi::Presenter.payload(
            context, data,
            filters: {
              student_id:, name: name.presence, grade_ids: effective_grades.presence,
              channel:, score:, warning_only: warning_only.presence,
              semester_id:, from_date:, to_date:
            },
            pagination:, warnings:
          )
        end

        private
          def filter_semester(scope, context, semester_id)
            semester = semester_id.to_s == "current" ? context.require_semester! : context.campuse.semesters.find_by(id: semester_id)
            raise McpApi::Error.new("学期不存在或不属于当前校区") unless semester

            scope.where(semester_id: semester.id)
          end

          def parse_date(value)
            Date.parse(value.to_s)
          rescue Date::Error
            raise McpApi::Error.new("日期格式应为 YYYY-MM-DD")
          end
      end
    end
  end
end
