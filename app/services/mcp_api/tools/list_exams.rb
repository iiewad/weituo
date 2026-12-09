module McpApi
  module Tools
    class ListExams < Base
      tool_name "list_exams"
      title "考试列表"
      description "按学期列出成绩收集的考试：覆盖年级、是否当前考试、应录 / 已录人数与完成率。只读，可继续用 get_exam_scores 查看成绩明细。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_ids: { type: "array", items: { type: "integer" }, description: "限定年级 id，不传用账号全部授权年级" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, grade_ids: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_exam_scores, message: "无权限查看成绩")
          semester = context.require_semester!
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)

          exams = context.campuse.exams.where(semester_id: semester.id)
            .order(created_at: :desc, id: :desc).to_a
          # 年级主任只能看到覆盖了自己授权年级的考试
          if context.access.grade_director?
            exams = exams.select { |exam| (exam.covered_grade_ids & effective_grades).any? }
          end

          slice, pagination = McpApi::Presenter.paginate(exams, page:, per_page:)
          rows = slice.map { |exam| exam_hash(context, exam, effective_grades) }

          McpApi::Presenter.payload(
            context,
            { semester: context.semester_hash(semester), exams: rows },
            filters: { grade_ids: effective_grades.presence },
            pagination:, warnings:
          )
        end

        private
          def exam_hash(context, exam, grade_ids)
            cohort = exam.cohort.where(grade_id: grade_ids)
            total = cohort.count
            done = ExamRecord.where(exam_id: exam.id, student_id: cohort.select(:id)).count

            {
              exam_id: exam.id,
              name: exam.name,
              semester: context.semester_hash(exam.semester),
              covered_grades: exam.covered_grades.where(id: grade_ids).map do |grade|
                { grade_id: grade.id, grade: grade.name }
              end,
              current_grade_ids: exam.current_grade_ids & grade_ids,
              subjects: exam_subjects(context, exam).map { |subject| { subject_id: subject.id, subject: subject.name } },
              total_students: total,
              recorded_students: done,
              completion_rate: total.zero? ? 0 : (done * 100.0 / total).round(1)
            }
          end

          # 与后台成绩页一致：有收集配置时只列配置过的科目，否则退回校区全部科目
          def exam_subjects(context, exam)
            return context.campuse.subjects.ordered unless exam.full_scores_configured?

            context.campuse.subjects.where(id: exam.exam_full_scores.select(:subject_id)).ordered
          end
      end
    end
  end
end
