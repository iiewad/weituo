# 访问统计：仅服务端记录访问 + 自定义业务事件，不启用 JS/API 埋点与地理编码。
class Ahoy::Store < Ahoy::DatabaseStore
end

# 本应用为 Rails 8 cookie-session 认证，没有 current_user。
# 注意：ahoy 的 track_ahoy_visit 在认证 before_action 之前运行，
# 因此访问创建时 user 为空；登录态由 ApplicationController 的 authenticate_ahoy_user 补齐。
Ahoy.user_method = ->(_controller) { Current.user }

Ahoy.api = false
Ahoy.geocode = false
Ahoy.track_bots = false
# 集成测试的 User-Agent 是 "Rails Testing"，ahoy 会判为爬虫而跳过埋点；
# 仅测试环境放开，便于断言事件已写入。
Ahoy.track_bots = true if Rails.env.test?
Ahoy.mask_ips = true
Ahoy.visit_duration = 4.hours
Ahoy.server_side_visits = true
Ahoy.cookie_options = { same_site: :lax, httponly: true }
