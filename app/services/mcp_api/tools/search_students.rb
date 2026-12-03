module McpApi
  module Tools
    class SearchStudents < Base
      tool_name "search_students"
      title "搜索学员"
      description "按姓名、年级、日校和当前学期报名状态搜索学员。只返回姓名、年级、日校、管理人和状态，不返回手机、监护人、住址或备注。"
      input_schema(
        properties: {
          name: { type: "string", description: "姓名模糊搜索" },
          student_id: { type: "integer", description: "按学员 id 精确查询" },
          grade_ids: { type: "array", items: { type: "integer" }, description: "限定年级 id" },
          day_school_id: { type: "integer", description: "限定日校 id" },
          status: {
            type: "string", enum: %w[all in_class out_class not_in_class deleted],
            description: "当前学期报名状态：在班 / 有退课 / 未入班 / 已删除；默认 all"
          },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, name: nil, student_id: nil, grade_ids: nil, day_school_id: nil, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_students, message: "无权限查看学员")

          warnings = []
          effective_grades = context.effective_grade_ids(grade_ids, warnings:)
          scope = context.access.editable_students(Student).where(grade_id: effective_grades)
          scope = scope.where(id: student_id) if student_id.present?
          if day_school_id.present?
            day_school = context.campuse.day_schools.find_by(id: day_school_id)
            raise McpApi::Error.new("日校不存在或不属于当前校区") unless day_school

            scope = scope.where(day_school_id: day_school.id)
          end
          status = status.to_s
          status = "all" unless %w[all in_class out_class not_in_class deleted].include?(status)

          scope = scope.deleted if status == "deleted"
          scope = scope.active if status != "deleted" && status != "all"
          scope = scope.where("students.name LIKE ?", "%#{Student.sanitize_sql_like(name.to_s.strip)}%") if name.present?

          if status.in?(%w[in_class out_class not_in_class])
            statuses = current_semester_statuses(context)
            scope = case status
            when "in_class" then scope.where(id: statuses[:in])
            when "out_class" then scope.where(id: statuses[:out])
            else scope.where.not(id: statuses[:in]).where.not(id: statuses[:out])
            end
          end

          rows = scope.includes(:grade, :day_school).order(:grade_id, :name).to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page:)
          status_map = statuses_for(context, slice.map(&:id))
          managers = GradeDirectorAssignment.for_students(
            slice.map(&:id), campuse: context.campuse, semester: context.semester
          )

          mapped = slice.map do |student|
            {
              student_id: student.id,
              name: student.identity_label,
              grade_id: student.grade_id,
              grade: student.grade&.name,
              day_school: student.day_school&.name,
              manager: managers[student.id]&.name,
              status: student.deleted_at ? "deleted" : (status_map[student.id] || "not_in_class"),
              deleted: student.deleted_at.present?
            }
          end

          McpApi::Presenter.payload(
            context,
            { students: mapped },
            filters: {
              name: name.presence, student_id:, day_school_id:,
              grade_ids: effective_grades.presence, status:
            },
            pagination:, warnings:
          )
        end

        private
          def current_semester_statuses(context)
            semester_id = context.semester&.id
            return { in: Student.none, out: Student.none } unless semester_id

            base = KlassStudent.active.joins(:semester_klass)
              .where(semester_klasses: { semester_id: })
            { in: base.where(status: "in").select(:student_id), out: base.where(status: "out").select(:student_id) }
          end

          def statuses_for(context, student_ids)
            return {} if student_ids.empty? || context.semester.nil?

            rows = KlassStudent.active.joins(:semester_klass)
              .where(semester_klasses: { semester_id: context.semester.id }, student_id: student_ids)
              .group(:student_id, :status).count
            flags = Hash.new { |hash, key| hash[key] = { in: false, out: false } }
            rows.each do |(student_id, status), _count|
              status = KlassStudent.statuses.key(status) || status.to_s
              flags[student_id][:in] = true if status == "in"
              flags[student_id][:out] = true if status == "out"
            end
            flags.transform_values do |value|
              if value[:in] then "in_class"
              elsif value[:out] then "out_class"
              else "not_in_class"
              end
            end
          end
      end
    end
  end
end
