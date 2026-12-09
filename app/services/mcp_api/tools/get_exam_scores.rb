module McpApi
  module Tools
    class GetExamScores < Base
      tool_name "get_exam_scores"
      title "考试成绩明细"
      description "按考试列出应录学员的各科分数 / 满分 / 折算成绩 / 日校单科排名、总分与年级排名，可按年级、班级、班型、姓名和录入状态筛选。只读。"
      input_schema(
        properties: {
          exam_id: { type: "integer", description: "考试 id，来自 list_exams" },
          grade_ids: { type: "array", items: { type: "integer" }, description: "限定年级 id，不传用账号全部授权年级" },
          klass_id: { type: "integer", description: "限定考试所属学期里的班级 id" },
          genre_ids: {
            type: "array", items: { type: "string" }, enum: SemesterKlass::GENRE_MAP.values,
            description: "班型代码：TG/JY/XZ/XQ/CC"
          },
          name: { type: "string", description: "姓名模糊搜索" },
          status: {
            type: "string", enum: %w[all done pending],
            description: "录入状态：done 已录 / pending 未录；默认 all"
          },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: [ "exam_id" ]
      )

      class << self
        def execute(context, exam_id:, grade_ids: nil, klass_id: nil, genre_ids: nil, name: nil, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:view_exam_scores, message: "无权限查看成绩")
          exam = find_exam!(context, exam_id)
          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)
          subjects = exam_subjects(context, exam)
          cohort = exam.cohort.where(grade_id: effective_grades)

          roster = filtered_roster(context, exam, cohort, effective_grades, klass_id:, genre_ids:, name:, status:, warnings:)
          slice, pagination = McpApi::Presenter.paginate_scope(
            roster.includes(:grade, :day_school).order(:grade_id, :name, :name_seq, :id),
            page:, per_page:
          )
          records = ExamRecord.where(exam_id: exam.id, student_id: slice.map(&:id))
            .includes(:grade, :exam_scores).index_by(&:student_id)

          data = {
            exam: {
              exam_id: exam.id,
              name: exam.name,
              semester: context.semester_hash(exam.semester),
              covered_grades: exam.covered_grades.where(id: effective_grades).map do |grade|
                { grade_id: grade.id, grade: grade.name }
              end,
              current_grade_ids: exam.current_grade_ids & effective_grades,
              full_scores_configured: exam.full_scores_configured?
            },
            subjects: subjects.map { |subject| { subject_id: subject.id, subject: subject.name } },
            summary: summary(exam, cohort),
            rows: slice.map { |student| row_hash(student, records[student.id], subjects) }
          }

          McpApi::Presenter.payload(
            context,
            data,
            filters: {
              grade_ids: effective_grades.presence, klass_id: klass_id.presence,
              genre_ids: genre_codes(genre_ids).presence, name: name.presence,
              status: normalize_status(status)
            },
            pagination:, warnings:
          )
        end

        private
          def find_exam!(context, exam_id)
            exam = context.campuse.exams.includes(:semester).find_by(id: exam_id)
            # 考试覆盖年级与年级主任的授权年级没有交集时，等同于看不到这场考试
            if exam && context.access.grade_director? && (exam.covered_grade_ids & context.allowed_grade_ids).empty?
              exam = nil
            end
            exam || raise(McpApi::Error.new("考试不存在或无权访问", code: "not_found"))
          end

          def filtered_roster(context, exam, roster, grade_ids, klass_id:, genre_ids:, name:, status:, warnings:)
            if klass_id.present?
              klass = context.campuse.semester_klasses
                .where(semester_id: exam.semester_id, grade_id: grade_ids)
                .find_by(id: klass_id)
              if klass
                roster = roster.where(id: enrolled_student_ids(klass.id))
              else
                warnings << "班级不存在、不属于考试学期或不在授权范围，已忽略班级筛选"
              end
            end

            codes = genre_codes(genre_ids)
            if codes.any?
              klass_ids = context.campuse.semester_klasses
                .where(semester_id: exam.semester_id, grade_id: grade_ids, genre: codes).select(:id)
              roster = roster.where(id: KlassStudent.active.where(status: "in", semester_klass_id: klass_ids).select(:student_id))
            end

            if name.present?
              roster = roster.where("students.name LIKE ?", "%#{Student.sanitize_sql_like(name.to_s.strip)}%")
            end

            case normalize_status(status)
            when "done" then roster.where(id: recorded_student_ids(exam))
            when "pending" then roster.where.not(id: recorded_student_ids(exam))
            else roster
            end
          end

          def enrolled_student_ids(semester_klass_id)
            KlassStudent.active.where(status: "in", semester_klass_id:).select(:student_id)
          end

          def recorded_student_ids(exam)
            ExamRecord.where(exam_id: exam.id).select(:student_id)
          end

          def genre_codes(genre_ids)
            Array(genre_ids).map(&:to_s).uniq & SemesterKlass::GENRE_MAP.values
          end

          def normalize_status(status)
            value = status.to_s
            %w[done pending].include?(value) ? value : "all"
          end

          def exam_subjects(context, exam)
            return context.campuse.subjects.ordered unless exam.full_scores_configured?

            context.campuse.subjects.where(id: exam.exam_full_scores.select(:subject_id)).ordered
          end

          # 统计口径与后台一致：按考试应录名单（授权年级）算，不受姓名 / 班级 / 状态筛选影响
          def summary(exam, cohort)
            total = cohort.count
            done = cohort.where(id: recorded_student_ids(exam)).count
            { total_students: total, recorded_students: done, pending_students: total - done,
              completion_rate: total.zero? ? 0 : (done * 100.0 / total).round(1) }
          end

          def row_hash(student, record, subjects)
            {
              student_id: student.id,
              name: student.identity_label,
              grade_id: student.grade_id,
              grade: (record&.grade || student.grade)&.name,
              day_school: student.day_school&.name,
              day_school_class_name: student.day_school_class_name,
              recorded: record.present?,
              total_score: record&.total_score,
              grade_rank: record&.grade_rank,
              updated_at: record&.updated_at&.iso8601,
              scores: subjects.filter_map do |subject|
                score = record&.score_for(subject.id)
                next unless score

                {
                  subject_id: subject.id, subject: subject.name,
                  score: score.score, full_score: score.full_score,
                  converted_score: score.converted_score,
                  converted_full_score: score.converted_full_score,
                  subject_rank: score.subject_rank
                }
              end
            }
          end
      end
    end
  end
end
