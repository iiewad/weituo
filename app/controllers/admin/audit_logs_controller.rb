class Admin::AuditLogsController < AdminController
  before_action :require_admin

  PER_PAGE = 30
  TABS = { "director" => "年级主任变更", "semester" => "学期锁定与更正" }.freeze

  def index
    @tab = params[:tab].presence_in(TABS.keys) || "director"
    @campuses = Current.school.campuses.order(:name)
    @campuse = @campuses.find_by(id: params[:campuse_id]) if params[:campuse_id].present?

    if @tab == "semester"
      load_semester_logs
    else
      load_director_logs
    end
  end

  private
    def load_director_logs
      @events = GradeDirectorAuditLog::EVENTS
      @event = params[:event].presence_in(@events.keys)
      @directors = User.where(
        id: UserCampuse.student_managers.where(school_id: Current.school.id).select(:user_id)
      ).order(:name)
      @director = @directors.find_by(id: params[:user_id]) if params[:user_id].present?

      scope = GradeDirectorAuditLog.where(campuse_id: @campuses.select(:id))
      scope = scope.where(event: @event) if @event
      scope = scope.where(campuse_id: @campuse.id) if @campuse
      scope = scope.where(user_id: @director.id) if @director

      @logs = scope.includes(:user, :actor, :campuse, semester_klass: [ :semester, :grade, :subject ])
        .recent
        .page(params[:page]).per(PER_PAGE)
      @grades_by_id = Grade.where(campuse_id: @campuses.select(:id)).index_by(&:id)
    end

    # 阶段4：学期锁定与更正（切换 / 回退 / 解锁 / 重锁 / 解锁期更正写）
    def load_semester_logs
      @events = SemesterAuditLog::EVENTS
      @event = params[:event].presence_in(@events.keys)
      @actors = User.where(id: SemesterAuditLog.where(campuse_id: @campuses.select(:id)).select(:actor_id)).order(:name)
      @actor = @actors.find_by(id: params[:user_id]) if params[:user_id].present?

      scope = SemesterAuditLog.where(campuse_id: @campuses.select(:id))
      scope = scope.where(event: @event) if @event
      scope = scope.where(campuse_id: @campuse.id) if @campuse
      scope = scope.where(actor_id: @actor.id) if @actor

      @logs = scope.includes(:actor, :campuse, :from_semester, :to_semester)
        .recent
        .page(params[:page]).per(PER_PAGE)
    end
end
