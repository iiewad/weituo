module McpApi
  # 生成 15 分钟有效的签名下载链接；文件临时放在 Rails.cache，供 McpDownloadsController 读取。
  module ExportLink
    EXPIRES_IN = 15.minutes
    CACHE_PREFIX = "mcp_export:"
    VERIFIER_PURPOSE = "mcp_export"

    module_function

    def verifier
      @verifier ||= ActiveSupport::MessageVerifier.new(
        Rails.application.key_generator.generate_key(VERIFIER_PURPOSE, 32),
        digest: "SHA256", url_safe: true
      )
    end

    def create(context, binary:, filename:, content_type:)
      raise McpApi::Error.new("导出地址未配置", code: "internal_error") if context.base_url.blank?

      key = SecureRandom.urlsafe_base64(24)
      Rails.cache.write("#{CACHE_PREFIX}#{key}", binary, expires_in: EXPIRES_IN)
      token = verifier.generate(
        { key:, filename: }, expires_in: EXPIRES_IN, purpose: VERIFIER_PURPOSE
      )

      {
        download_url: "#{context.base_url}/mcp/downloads/#{token}",
        filename:,
        content_type:,
        expires_in_seconds: EXPIRES_IN.to_i
      }
    end
  end
end
