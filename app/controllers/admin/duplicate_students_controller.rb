class Admin::DuplicateStudentsController < AdminController
  before_action -> { require_capability!(:manage_students, message: "无权限访问该页面") }

  def index
    scope = Student.filter_by_duplicate_names(
      access.editable_students(Student).active,
      Current.campuse.id
    )
    @students = scope
      .left_joins(:grade)
      .preload(:grade, :day_school, :in_semester)
      .order("grades.level, students.name, students.name_seq, students.id")
      .page(params[:page]).per(Student.default_per_page)

    @managers_by_student = GradeDirectorAssignment.for_students(
      @students.map(&:id), campuse: Current.campuse, semester: Current.semester
    )
  end
end
