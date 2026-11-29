class Mobile::HomeController < MobileController
  def index
    @class_count = Current.semester ? campuse_semester_klasses.count : 0
    @active_student_count = if Current.semester
      KlassStudent.active.where(semester_klass_id: campuse_semester_klasses.select(:id), status: "in").count
    else
      0
    end
    @campuses = Current.user.campuses.includes(:semesters).order(:id)
    # 切换校区后接着选该校区学期（校区与学期是一对多，级联选择）
    @semesters_by_campus = @campuses.to_h do |campuse|
      [ campuse.id, campuse.semesters.sort_by(&:seq).map { |semester| { id: semester.id, name: semester.name } } ]
    end
  end
end
