module McpApi
  module Tools
    class GetStudentProfile < Base
      tool_name "get_student_profile"
      title "学员画像"
      description "返回单个学员的基本信息、当前班级、历史班级摘要、出勤汇总、预留记录、排除记录和推荐关系。不返回手机、监护人、住址、备注等敏感字段。"
      input_schema(
        properties: {
          student_id: { type: "integer", description: "学员 id" }
        },
        required: [ "student_id" ]
      )

      class << self
        def execute(context, student_id:, **)
          context.require_capability!(:manage_students, message: "无权限查看学员")
          student = context.access.editable_students(Student).includes(:grade, :day_school, :in_semester).find_by(id: student_id)
          raise McpApi::Error.new("学员不存在或无权访问", code: "not_found") unless student

          manager = GradeDirectorAssignment.for_students(
            [ student.id ], campuse: context.campuse, semester: context.semester
          )[student.id]

          data = {
            student: {
              student_id: student.id, name: student.identity_label,
              grade_id: student.grade_id, grade: student.grade&.name,
              day_school: student.day_school&.name,
              manager: manager&.name,
              in_semester: student.in_semester&.name,
              deleted: student.deleted_at.present?,
              created_at: student.created_at.iso8601
            },
            current_classes: current_classes(context, student),
            history: history(context, student),
            attendance_summary: attendance_summary(student),
            reservations: reservations(context, student),
            exclusions: exclusions(context, student),
            referral: referral(student)
          }

          McpApi::Presenter.payload(context, data)
        end

        private
          def current_classes(context, student)
            return [] unless context.semester

            rows = KlassStudent.active.joins(:semester_klass)
              .where(student_id: student.id, status: "in")
              .where(semester_klasses: { semester_id: context.semester.id })
              .includes(semester_klass: [ :grade, :subject, :teacher ])
            rows.map { |row| class_hash(row.semester_klass, status: "in") }
          end

          def history(context, student)
            rows = KlassStudent.where(student_id: student.id)
              .joins(:semester_klass)
              .includes(semester_klass: [ :semester, :subject, :teacher ])
              .order("semesters.seq DESC, semester_klasses.seq DESC")
            rows.group_by { |row| row.semester_klass.semester }.map do |semester, entries|
              {
                semester: context.semester_hash(semester),
                classes: entries.map do |row|
                  class_hash(row.semester_klass, status: row.status).merge(archived: row.archived_at.present?)
                end
              }
            end
          end

          def class_hash(klass, status:)
            {
              semester_klass_id: klass.id, name: klass.name,
              grade: klass.grade&.name, subject: klass.subject&.name,
              teacher: klass.teacher&.name,
              genre: klass.genre, genre_label: SemesterKlass::GENRE_MAP_REVERSE[klass.genre],
              status:
            }
          end

          def attendance_summary(student)
            ids = KlassStudent.where(student_id: student.id).select(:id)
            counts = McpApi::AttendanceStatuses.normalize(Attendance.where(klass_student_id: ids).group(:status).count)
            {
              counts:,
              total: counts.values.sum,
              attended: counts["normal"].to_i + counts["filled"].to_i
            }
          end

          def reservations(context, student)
            return [] if student.deleted_at.present?

            context.access.visible_reservations
              .where(student_id: student.id)
              .includes(:semester, :grade, :subject, :teacher, :semester_klass)
              .order(created_at: :desc)
              .map do |reservation|
                {
                  semester: context.semester_hash(reservation.semester),
                  grade: reservation.grade&.name,
                  subject: reservation.subject&.name,
                  genre: reservation.genre,
                  genre_label: SemesterKlass::GENRE_MAP_REVERSE[reservation.genre],
                  teacher: reservation.teacher&.name,
                  status: reservation.generated? ? "generated" : "pending",
                  semester_klass_id: reservation.semester_klass_id
                }
              end
          end

          def exclusions(context, student)
            StudentExclusion.where(campuse_id: context.campuse.id, student_id: student.id)
              .joins(:semester).includes(:semester, :rich_text_reason)
              .order("semesters.seq DESC, student_exclusions.created_at DESC")
              .map do |exclusion|
                {
                  semester: context.semester_hash(exclusion.semester),
                  status: exclusion.status,
                  reason: exclusion.reason&.to_plain_text.to_s.first(200).presence,
                  requested_at: exclusion.created_at.iso8601,
                  reviewed_at: exclusion.reviewed_at&.iso8601
                }
              end
          end

          def referral(student)
            received = student.received_referral
            {
              referred_by: received&.referrer&.identity_label,
              referred_by_grade: received&.referrer&.grade&.name,
              referrals_made_count: student.given_referrals.count
            }
          end
      end
    end
  end
end
