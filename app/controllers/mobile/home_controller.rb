class Mobile::HomeController < MobileController
  def index
    @class_count = Current.semester ? campuse_semester_klasses.count : 0
    @active_student_count = if Current.semester
      KlassStudent.active.where(semester_klass_id: campuse_semester_klasses.select(:id), status: "in").count
    else
      0
    end
    @campuses = Current.user.campuses.order(:id)
  end
end
