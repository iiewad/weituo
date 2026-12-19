# 学员表单参数与「年级 / 日校 / 入学学期属于当前授权范围」的校验，桌面与手机端共用
module StudentScope
  extend ActiveSupport::Concern

  private
    def student_params
      params.require(:student).permit(
        :day_school_id, :day_school_class_name, :name, :name_seq, :phone, :layer, :gender, :birthday, :in_semester_id, :grade_id, :address, :remark, :referrer_id,
        guardians_attributes: [ :id, :name, :phone, :relationship, :occupation, :_destroy ]
      )
    end

    # current_in_semester_id：编辑学员时传入其现值，历史学员保持原入学学期不改仍允许保存；
    # 新选入学学期只允许当前学期与下学期（历史锁定 / 更晚未来不回落不静默）
    def student_scope_valid?(current_in_semester_id: nil)
      grade_id = params.dig(:student, :grade_id)
      day_school_id = params.dig(:student, :day_school_id)
      in_semester_id = params.dig(:student, :in_semester_id)
      grade_ok = grade_id.blank? || Current.user.grades_by_campuse(Current.campuse.id).exists?(id: grade_id)
      day_school_ok = day_school_id.blank? || Current.campuse.day_schools.exists?(id: day_school_id)
      in_semester_ok = in_semester_id.blank? ||
        in_semester_id.to_s == current_in_semester_id.to_s ||
        SemesterWritePolicy.preparable?(Current.campuse.semesters.find_by(id: in_semester_id))

      grade_ok && day_school_ok && in_semester_ok
    end

    # 当前学期内的报名记录，「在班 / 有退课 / 未入班」筛选与计数共用
    def klass_students_in_current_semester
      KlassStudent.active.joins(:semester_klass).where(
        semester_klasses: { semester_id: Current.semester.id }
      )
    end

    # 当前学期在班学员 id 子查询：active 且 status=in（在班学员管理与未入班跟进共用口径）
    def current_semester_in_class_student_ids
      klass_students_in_current_semester.where(status: "in").distinct.select(:student_id)
    end

    def apply_filter(scope, filter)
      ks = klass_students_in_current_semester
      case filter
      when "in_class"
        scope.where(id: ks.where(status: "in").select(:student_id))
      when "out_class"
        scope.where(id: ks.where(status: "out").select(:student_id))
      when "not_in_class"
        scope.where.not(id: ks.where(status: %w[in out]).select(:student_id))
      else
        scope
      end
    end
end
