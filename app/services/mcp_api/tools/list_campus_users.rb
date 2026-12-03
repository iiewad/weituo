module McpApi
  module Tools
    class ListCampusUsers < Base
      tool_name "list_campus_users"
      title "校区用户"
      description "列出当前校区的账号授权：姓名、角色、授权年级与班型、是否已存档。不返回密码等敏感信息。"
      input_schema(
        properties: {
          status: { type: "string", enum: %w[active archived all], description: "账号状态；默认 active" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 50，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, status: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_users, message: "无权限查看用户")
          status = status.to_s
          status = "active" unless %w[active archived all].include?(status)

          grants = UserCampuse.where(campuse_id: context.campuse.id)
            .joins(:user).includes(:user)
            .order("user_campuses.role ASC, users.name ASC")
          grants = grants.where(users: { archived_at: nil }) if status == "active"
          grants = grants.where.not(users: { archived_at: nil }) if status == "archived"

          rows = grants.to_a
          slice, pagination = McpApi::Presenter.paginate(rows, page:, per_page: per_page || 50)
          grade_names = context.campuse.grades.pluck(:id, :name).to_h

          data = {
            rows: slice.map do |grant|
              {
                user_id: grant.user_id, name: grant.user.name,
                role: grant.role, role_label: UserCampuse::ROLES[grant.role.to_sym],
                grade_ids: Array(grant.grade_ids).map(&:to_i),
                grades: Array(grant.grade_ids).map { |id| grade_names[id.to_i] }.compact,
                genre_ids: Array(grant.genre_ids),
                genre_labels: Array(grant.genre_ids).map { |code| SemesterKlass::GENRE_MAP_REVERSE[code] }.compact,
                archived: grant.user.archived_at.present?
              }
            end
          }

          McpApi::Presenter.payload(context, data, filters: { status: }, pagination:)
        end
      end
    end
  end
end
