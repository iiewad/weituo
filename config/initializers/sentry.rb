# 线上错误上报。DSN 放在 Rails credentials（sentry.dsn，见 README「部署」），
# 本地与测试环境不上报。只收错误，不做性能追踪，请求参数由 SentryScrubber 统一脱敏。
Sentry.init do |config|
  config.dsn = Rails.application.credentials.dig(:sentry, :dsn)
  config.enabled_environments = %w[production]
  config.environment = Rails.env
  config.traces_sample_rate = 0.0
  config.profiles_sample_rate = 0.0

  data = config.data_collection
  # 自动用户信息（ip）、cookie、查询串都不上传；查询串里有学员姓名搜索关键字
  data.user_info = false
  data.cookies.mode = :off
  data.url_query_params.mode = :off
  # 表单参数保留用于定位，但 before_send 会按 SentryScrubber 的字段表脱敏
  data.http_bodies = [ :incoming_request ]
  data.graphql.document = false
  data.graphql.variables = false
  data.database_query_data = false
  data.queues = false

  # 用 lambda 延迟解析常量：initializer 执行时 app/models 还没进入自动加载
  config.before_send = ->(event, hint) { SentryScrubber.call(event, hint) }
end
