class Admin::UsersController < AdminController
  USER_STATUSES = %w[active archived all].freeze

  before_action -> { require_capability!(:manage_users) }
  before_action :sanitize_admin_grants!, only: [ :create, :update ]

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
    @permission_previews = build_permission_previews
    @sync_runs = GradeDirectorSyncRun
      .where(user_id: users_in_current_school.select(:id))
      .includes(:user)
      .recent
      .limit(10)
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
      notice += "，#{@ignored_admin_grants} 条超级管理员授权已忽略" if @ignored_admin_grants.to_i.positive?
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
      notice += "，#{@ignored_admin_grants} 条超级管理员授权已忽略" if @ignored_admin_grants.to_i.positive?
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
    if !access.admin? && @user.super_admin?
      redirect_to admin_users_path(status: status_param), alert: "不能存档超级管理员"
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
    if !access.admin? && @user.super_admin?
      redirect_to admin_users_path(status: status_param), alert: "不能恢复超级管理员"
      return
    end

    @user.restore!
    redirect_to admin_users_path(status: status_param), notice: "#{@user.name} 已恢复"
  end

  # 手动补同步：处理管理员后来新建、当前学期尚未归到主任名下的班级。
  def sync_grade_director
    @user = users_in_current_school.active.find(params[:id])
    unless UserCampuse.grade_directors.where(user_id: @user.id, school_id: Current.school.id).exists?
      redirect_to admin_users_path(status: status_param), alert: "该账号没有年级主任授权"
      return
    end

    GradeDirectorSyncRun.enqueue!(
      user: @user,
      job_type: "assignment",
      params: { "school_id" => Current.school.id }
    )
    redirect_to admin_users_path(status: status_param), notice: "已提交当前学期班级归属同步"
  end

  # 失败的后台任务重试：按原任务参数新建执行记录并重新入队。
  def retry_sync
    run = GradeDirectorSyncRun.where(user_id: users_in_current_school.select(:id)).find(params[:run_id])
    unless run.failed?
      redirect_to admin_users_path(status: status_param), alert: "只有失败的任务可以重试"
      return
    end

    run.retry!
    redirect_to admin_users_path(status: status_param), notice: "已重新提交#{run.job_type_label}任务"
  end

  private
    def status_param
      params[:status].presence_in(USER_STATUSES)
    end

    # 权限预览按「当前校区 + 当前学期」统计，分别展示角色、可见模块与数据范围。
    def build_permission_previews
      return {} unless Current.campuse && Current.semester

      managed_counts = managed_student_counts

      @users.each_with_object({}) do |user, previews|
        grant = user.user_campuses.find { |user_campuse| user_campuse.campuse_id == Current.campuse.id }
        next unless grant

        access = AdminAccess.new(user:, campuse: Current.campuse, semester: Current.semester)
        previews[user.id] = {
          campus_name: Current.campuse.name,
          role_label: grant.role_label,
          grade_names: Array(grant.grade_ids).map { |id| @grades_by_id[id.to_i]&.name }.compact,
          genre_names: Array(grant.genre_ids).filter_map { |code| SemesterKlass::GENRE_MAP_REVERSE[code] },
          modules: AdminAccess.module_labels_for(grant.role),
          klass_count: access.visible_klasses(
            SemesterKlass.where(campuse_id: Current.campuse.id, semester_id: Current.semester.id)
          ).count,
          student_count: access.editable_students(Student).active.count,
          managed_count: grant.student_manager? ? managed_counts[user.id].to_i : nil
        }
      end
    end

    # 当前校区当前学期的学员管理人分布，一次计算供所有管理人复用。
    def managed_student_counts
      return {} unless UserCampuse.student_managers.where(campuse_id: Current.campuse.id).exists?

      student_ids = Student.active.where(campuse_id: Current.campuse.id).pluck(:id)
      GradeDirectorAssignment
        .for_students(student_ids, campuse: Current.campuse, semester: Current.semester)
        .values
        .each_with_object(Hash.new(0)) { |director, counts| counts[director.id] += 1 }
    end

    # 管理员不能授予/修改/删除超级管理员授权：直接丢弃这些行，
    # 避免降级已有超管（`role` 下拉无 admin 时浏览器会提交默认值）或越权提权。
    def sanitize_admin_grants!
      @ignored_admin_grants = 0
      return if access.admin?

      rows = params.dig(:user, :user_campuses_attributes)
      return if rows.blank?

      rows = rows.to_unsafe_h if rows.respond_to?(:to_unsafe_h)
      rows.keys.each do |key|
        next unless admin_grant?(rows[key])

        rows.delete(key)
        @ignored_admin_grants += 1
      end
      params[:user][:user_campuses_attributes] = rows
    end

    def admin_grant?(row)
      return false unless row.is_a?(Hash)
      return true if row["role"].to_s == "admin"

      id = row["id"].presence
      return false if id.blank?

      UserCampuse.find_by(id: id)&.role == "admin"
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

      GradeDirectorSyncRun.enqueue!(
        user: user,
        job_type: "assignment",
        params: { "school_id" => Current.school.id }
      )
      true
    end

    def grade_director_pair_params(pairs)
      pairs.map do |campuse_id, grade_id, genre|
        { "campuse_id" => campuse_id, "grade_id" => grade_id, "genre" => genre }
      end
    end

    def enqueue_grade_director_class_cleanup(user, removed_pairs)
      return false if removed_pairs.empty?

      GradeDirectorSyncRun.enqueue!(
        user: user,
        job_type: "cleanup",
        params: { "removed_pairs" => grade_director_pair_params(removed_pairs) }
      )
      true
    end

    # 班型授权只对管理员与年级主任生效：其他角色清空，班型代码按固定五项收敛
    def sanitize_genre_ids!
      rows = params.dig(:user, :user_campuses_attributes)
      return unless rows

      rows.each_value do |row|
        if %w[grade_director manager].include?(row[:role])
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
