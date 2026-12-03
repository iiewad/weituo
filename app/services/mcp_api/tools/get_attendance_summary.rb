module McpApi
  module Tools
    class GetAttendanceSummary < Base
      tool_name "get_attendance_summary"
      title "出勤汇总"
      description "按学期汇总考勤状态次数、出勤率；可限定年级或单个班级。默认只返回聚合，不返回整表明细。"
      input_schema(
        properties: {
          semester_id: { type: [ "integer", "string" ], description: "学期 id 或 current；不传使用当前学期" },
          grade_id: { type: "integer", description: "限定年级 id" },
          semester_klass_id: { type: "integer", description: "限定班级 id" }
        },
        required: []
      )


      class << self
        def execute(context, grade_id: nil, semester_klass_id: nil, **)
          context.require_capability!(:manage_klasses, message: "无权限查看考勤")
          semester = context.require_semester!
          grade_ids = context.allowed_grade_ids
          grade_ids = [ context.grade_in_scope!(grade_id).id ] if grade_id.present?

          scope = Attendance.joins(klass_student: :semester_klass)
            .where(semester_klasses: { campuse_id: context.campuse.id, semester_id: semester.id, grade_id: grade_ids })

          klass = nil
          if semester_klass_id.present?
            klass = context.campuse.semester_klasses
              .where(grade_id: context.allowed_grade_ids, semester_id: semester.id)
              .find_by(id: semester_klass_id)
            raise McpApi::Error.new("班级不存在或无权访问", code: "not_found") unless klass

            scope = scope.where(klass_students: { semester_klass_id: klass.id })
          end

          counts = McpApi::AttendanceStatuses.normalize(scope.group(:status).count)
          total = counts.values.sum
          attended = counts["normal"].to_i + counts["filled"].to_i

          data = {
            semester: context.semester_hash(semester),
            semester_klass: klass && { id: klass.id, name: klass.name },
            counts:,
            status_labels: counts.keys.to_h { |status| [ status, McpApi::AttendanceStatuses.label(status) ] },
            total:,
            attended:,
            attendance_rate: McpApi::Presenter.rate(attended, total)
          }

          McpApi::Presenter.payload(context, data, filters: { grade_id:, semester_klass_id: })
        end
      end
    end
  end
end
