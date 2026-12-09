module McpApi
  module Tools
    class GetStudentExamScores < Base
      tool_name "get_student_exam_scores"
      title "学员成绩历史"
      description "返回单个学员最近若干场考试的总分、年级排名、各科分数 / 满分 / 折算成绩 / 日校单科排名，以及总分与单科趋势。只读。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" },
          limit: { type: "integer", description: "最多返回的考试场数，默认 12，最大 30" }
        },
        required: [ "student_id" ]
      )

      class << self
        def execute(context, student_id:, limit: nil, **)
          context.require_capability!(:view_exam_scores, message: "无权限查看成绩")
          student = context.access.editable_students(Student).includes(:grade, :day_school).find_by(id: student_id)
          raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student

          history = StudentExamHistory.new(student:, limit: limit_value(limit))
          rows = history.rows

          data = {
            student: {
              student_id: student.id, name: student.identity_label,
              grade_id: student.grade_id, grade: student.grade&.name,
              day_school: student.day_school&.name
            },
            summary: {
              exams_count: rows.size,
              latest_total: history.latest_total,
              best_total: history.best_total,
              best_grade_rank: history.best_grade_rank
            },
            exams: rows.map do |row|
              {
                exam_id: row.exam.id, exam: row.exam.name,
                semester: context.semester_hash(row.semester),
                grade: row.record.grade&.name,
                total_score: row.total_score, grade_rank: row.grade_rank,
                scores: row.scores.map do |score|
                  {
                    subject_id: score.subject_id, subject: score.subject.name,
                    score: score.score, full_score: score.full_score,
                    converted_score: score.converted_score,
                    converted_full_score: score.converted_full_score,
                    subject_rank: score.subject_rank
                  }
                end
              }
            end,
            subject_trends: history.subject_trends.map do |trend|
              {
                subject_id: trend.subject.id, subject: trend.subject.name,
                latest_score: trend.latest_score, latest_full_score: trend.latest_full_score,
                trend: trend.trend&.to_s,
                points: trend.points.map { |point| { exam: point.label, score: point.value } }
              }
            end
          }

          McpApi::Presenter.payload(context, data, semester: nil)
        end

        private
          def limit_value(limit)
            value = limit.to_i
            return StudentExamHistory::MAX_EXAMS if value <= 0

            [ value, 30 ].min
          end
      end
    end
  end
end
