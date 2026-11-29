class Mobile::SemesterKlassesController < MobileController
  include KlassDetailContext

  def index
    @sks = campuse_semester_klasses.includes(:grade, :subject, :teacher, :courses).to_a
      .sort_by { |sk| [ sk.grade.level, sk.subject.name, *sk.display_order_key ] }
    @active_counts = KlassStudent.active.where(semester_klass_id: @sks.map(&:id), status: "in")
      .group(:semester_klass_id).count
    @grade_groups = @sks.group_by(&:grade).sort_by { |grade, _| grade.level }
  end

  # 一次只操作一个课次：默认最近开课的课次，?course_id= 指向未开课课次时静默回退
  def attendance
    @sk = campuse_semester_klasses.find(params[:id])
    set_klass_row_context
    @started_courses = @courses.select(&:started?)
    @course = @started_courses.find { |course| course.id == params[:course_id].to_i } ||
      @started_courses.max_by { |course| [ course.start_date, course.seq ] }
    # 开课必须按顺序：只有第一个未开课课次可以从手机端开，其余等它开完再出现
    @next_course = @courses.find { |course| !course.started? }
  end
end
