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

    def student_scope_valid?
      grade_id = params.dig(:student, :grade_id)
      day_school_id = params.dig(:student, :day_school_id)
      in_semester_id = params.dig(:student, :in_semester_id)
      grade_ok = grade_id.blank? || Current.user.grades_by_campuse(Current.campuse.id).exists?(id: grade_id)
      day_school_ok = day_school_id.blank? || Current.campuse.day_schools.exists?(id: day_school_id)
      in_semester_ok = in_semester_id.blank? || Current.campuse.semesters.exists?(id: in_semester_id)

      grade_ok && day_school_ok && in_semester_ok
    end
end
