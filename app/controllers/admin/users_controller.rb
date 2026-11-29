class Admin::UsersController < AdminController
  USER_STATUSES = %w[active archived all].freeze

  before_action :require_admin

  def index
    @status = params[:status].presence_in(USER_STATUSES) || "active"
    scope = users_in_current_school
    scope = case @status
    when "archived" then scope.archived
    when "all" then scope
    else scope.active
    end

    @users = scope.includes(user_campuses: :campuse).order(:name)
    @campuses = Current.school.campuses.order(:name, :id)
    @grades = Grade.where(campuse_id: @campuses.select(:id)).order(:level).to_a
    @grades_by_id = @grades.index_by(&:id)
  end

  def create
    sanitize_grade_ids!
    sanitize_genre_ids!
    unless user_campuses_within_school?
      redirect_to admin_users_path, alert: "无权授予其他学校的校区权限"
      return
    end

    @user = User.new(user_params)
    if @user.save
      notice = "用户创建成功"
      notice += "，正在后台自动分配当前学期班级" if enqueue_grade_director_class_assignment(@user)
      redirect_to admin_users_path, notice: notice
    else
      redirect_to admin_users_path, alert: "用户创建失败，#{@user.errors.full_messages.join("；")}"
    end
  end

  def update
    sanitize_grade_ids!
    sanitize_genre_ids!
    unless user_campuses_within_school?
      redirect_to admin_users_path, alert: "无权授予其他学校的校区权限"
      return
    end

    @user = users_in_current_school.find(params[:id])
    if @user != Current.user && @user.super_admin? && params.dig(:user, :password).present?
      redirect_to admin_users_path, alert: "不能修改其他超级管理员的密码，请让对方通过「修改密码」自行修改"
      return
    end

    previous_pairs = UserCampuse.grade_director_pairs(@user.id, school: Current.school)

    if @user.update(user_params)
      current_pairs = UserCampuse.grade_director_pairs(@user.id, school: Current.school)
      added_pairs = current_pairs - previous_pairs
      removed_pairs = previous_pairs - current_pairs

      background = false
      background = true if added_pairs.any? && enqueue_grade_director_class_assignment(@user)
      background = true if enqueue_grade_director_class_cleanup(@user, removed_pairs)

      notice = "用户更新成功"
      notice += "，正在后台更新班级归属" if background
      redirect_to admin_users_path, notice: notice
    else
      redirect_to admin_users_path, alert: "用户更新失败，#{@user.errors.full_messages.join("；")}"
    end
  end

  # 存档：管理员离职后封存账号，清除登录态并从默认列表隐藏，历史授权与数据保留
  def archive
    @user = users_in_current_school.active.find(params[:id])
    if @user == Current.user
      redirect_to admin_users_path(status: status_param), alert: "不能存档当前登录的账号"
      return
    end

    removed_pairs = UserCampuse.grade_director_pairs(@user.id)
    @user.archive!

    notice = "#{@user.name} 已存档"
    notice += "，正在后台移除班级归属" if enqueue_grade_director_class_cleanup(@user, removed_pairs)
    redirect_to admin_users_path(status: status_param), notice: notice
  end

  def restore
    @user = users_in_current_school.archived.find(params[:id])
    @user.restore!
    redirect_to admin_users_path(status: status_param), notice: "#{@user.name} 已恢复"
  end

  private
    def status_param
      params[:status].presence_in(USER_STATUSES)
    end

    # 年级按校区隔离：前端 chip 过滤可被绕过，服务端再按行所属校区剔除越界的年级 id
    def sanitize_grade_ids!
      rows = params.dig(:user, :user_campuses_attributes)
      return unless rows

      rows.each_value do |row|
        next if row[:grade_ids].blank?

        campuse_id = row[:campuse_id].presence || UserCampuse.find_by(id: row[:id])&.campuse_id
        next if campuse_id.blank?

        allowed = Grade.where(campuse_id:).pluck(:id)
        row[:grade_ids] = Array(row[:grade_ids]).map(&:to_i).select { |id| allowed.include?(id) }
      end
    end

    # 年级主任的班级分配放到后台，避免保存用户时同步更新大量班级
    def enqueue_grade_director_class_assignment(user)
      return false if user.archived?
      return false unless UserCampuse.grade_directors.where(
        user_id: user.id, school_id: Current.school.id
      ).exists?

      GradeDirectorClassAssignmentJob.perform_later(user.id, Current.school.id)
      true
    end

    def grade_director_pair_params(pairs)
      pairs.map do |campuse_id, grade_id, genre|
        { "campuse_id" => campuse_id, "grade_id" => grade_id, "genre" => genre }
      end
    end

    def enqueue_grade_director_class_cleanup(user, removed_pairs)
      return false if removed_pairs.empty?

      GradeDirectorClassCleanupJob.perform_later(user.id, grade_director_pair_params(removed_pairs))
      true
    end

    # 班型授权只对年级主任生效：其他角色清空，班型代码按固定五项收敛
    def sanitize_genre_ids!
      rows = params.dig(:user, :user_campuses_attributes)
      return unless rows

      rows.each_value do |row|
        if row[:role] == "grade_director"
          row[:genre_ids] = Array(row[:genre_ids]).map(&:to_s)
            .select { |code| SemesterKlass::GENRE_MAP.value?(code) }.uniq
        else
          row[:genre_ids] = []
        end
      end
    end

    # 当前学校的账号 + 尚未分配任何校区的账号（后者不属于任何学校，需要在这里补授权）；
    # 只授权了其他学校的账号不展示。
    def users_in_current_school
      granted = User.where(id: UserCampuse.where(school_id: Current.school.id).select(:user_id))
      unassigned = User.where.not(id: UserCampuse.select(:user_id))
      granted.or(unassigned)
    end

    def user_campuses_within_school?
      rows = params.dig(:user, :user_campuses_attributes) || {}
      rows.each_value.all? do |row|
        if row[:id].present?
          user_campuse = UserCampuse.find_by(id: row[:id])
          next false unless user_campuse && user_campuse.school_id == Current.school.id
        end

        campuse_id = row[:campuse_id]
        campuse_id.blank? || Current.school.campuses.exists?(id: campuse_id)
      end
    end

    def user_params
      params.require(:user).permit(
        :name, :password,
        user_campuses_attributes: [ :id, :campuse_id, :role, :_destroy, grade_ids: [], genre_ids: [] ]
      )
    end
end
