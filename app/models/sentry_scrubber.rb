# Sentry 上报前的统一脱敏。
# 学员姓名、电话、住址、备注、监护人等都是个人信息，请求参数（表单体）与 breadcrumb
# 里命中这些字段一律替换为 [Filtered]，用户信息只保留账号 id。
module SentryScrubber
  FILTERED = "[Filtered]".freeze

  # 字段名命中即整值过滤；password / token 等凭证类一并处理
  SENSITIVE_KEY = /name|phone|address|remark|birthday|email|guardian|password|token|secret|session|cookie|csrf|captcha/i

  def self.call(event, _hint = nil)
    scrub_request(event.request)
    Array(event.breadcrumbs).each { |breadcrumb| scrub_breadcrumb(breadcrumb) }
    scrub_user(event)
    event
  end

  def self.scrub_request(request)
    return if request.nil?

    request.data = scrub_hash(request.data) if request.data.is_a?(Hash)
    request.query_string = FILTERED if request.query_string.present?
  end

  def self.scrub_breadcrumb(breadcrumb)
    return unless breadcrumb.respond_to?(:data=) && breadcrumb.data.present?

    breadcrumb.data = scrub_hash(breadcrumb.data)
  end

  def self.scrub_user(event)
    return if event.user.blank?

    id = event.user[:id] || event.user["id"]
    event.user = id ? { id: id } : {}
  end

  # 递归替换敏感字段；非基础类型（如上传文件）转成字符串，避免上报序列化失败
  def self.scrub_hash(value)
    case value
    when Hash
      value.each_with_object({}) do |(key, item), memo|
        memo[key] = sensitive_key?(key) ? FILTERED : scrub_hash(item)
      end
    when Array
      value.map { |item| scrub_hash(item) }
    when String, Numeric, TrueClass, FalseClass, NilClass
      value
    else
      value.to_s[0, 200]
    end
  end

  def self.sensitive_key?(key)
    key.to_s.match?(SENSITIVE_KEY)
  end
end
