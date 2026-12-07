class Admin::AuditLogsController < AdminController
  before_action :require_admin

  PER_PAGE = 30

  def index
    @events = GradeDirectorAuditLog::EVENTS
    @event = params[:event].presence_in(@events.keys)
    @campuses = Current.school.campuses.order(:name)
    @campuse = @campuses.find_by(id: params[:campuse_id]) if params[:campuse_id].present?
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
end
