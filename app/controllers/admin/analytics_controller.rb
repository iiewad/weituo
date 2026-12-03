class Admin::AnalyticsController < AdminController
  before_action :require_admin

  DAYS_OPTIONS = [ 7, 30, 90 ].freeze
  PER_PAGE = 30
  # 访问统计数据按北京时间展示与分日（数据库仍以 UTC 存储）。
  BEIJING = ActiveSupport::TimeZone["Asia/Shanghai"]
  BEIJING_OFFSET = "+08:00"

  def index
    @days = DAYS_OPTIONS.include?(params[:days].to_i) ? params[:days].to_i : 30
    @from = BEIJING.now.beginning_of_day - @days.days

    # ahoy 的 visit 没有校区列，按账号所属学校统一统计；同一账号跨校区切换不区分校区。
    school_user_ids = if Current.school
      UserCampuse.where(school_id: Current.school.id).select(:user_id)
    else
      UserCampuse.none.select(:user_id)
    end
    @users = User.where(id: school_user_ids).order(:name)
    @event_names = Ahoy::Event.where(user_id: school_user_ids).distinct.order(:name).pluck(:name)

    @user = @users.find_by(id: params[:user_id]) if params[:user_id].present?
    @event_name = params[:event_name].presence

    visits = Ahoy::Visit.where(user_id: school_user_ids).where(started_at: @from..)
    events = Ahoy::Event.where(user_id: school_user_ids).where(time: @from..)
    visits = visits.where(user_id: @user.id) if @user
    events = events.where(name: @event_name) if @event_name

    @visit_count = visits.count
    @visitor_count = visits.distinct.count(:visitor_token)
    @identified_user_count = visits.where.not(user_id: nil).distinct.count(:user_id)
    @event_count = events.count

    daily = visits.group(Arel.sql("DATE(CONVERT_TZ(started_at, '+00:00', '#{BEIJING_OFFSET}'))")).count
      .to_h { |date, count| [ date.to_date, count ] }
    @daily_series = (@from.to_date..BEIJING.today).map { |date| [ date, daily.fetch(date, 0) ] }
    @max_daily = @daily_series.map(&:last).max.to_i

    counts = visits.where.not(user_id: nil).group(:user_id).count.sort_by { |_, count| -count }.first(10)
    users_by_id = User.where(id: counts.map(&:first)).index_by(&:id)
    @top_users = counts.filter_map do |user_id, count|
      [ users_by_id[user_id], count ] if users_by_id[user_id]
    end

    @event_counts = events.group(:name).order(Arel.sql("COUNT(*) DESC")).count

    @recent_visits = visits.includes(:user).order(started_at: :desc).page(params[:page]).per(PER_PAGE)
    @recent_events = events.includes(:user, :visit).order(time: :desc).page(params[:events_page]).per(PER_PAGE)
  end
end
