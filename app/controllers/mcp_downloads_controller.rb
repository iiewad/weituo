# MCP 导出下载：签名链接 + Rails.cache 中的临时文件，不依赖登录态。
class McpDownloadsController < ActionController::API
  CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

  def show
    payload = McpApi::ExportLink.verifier.verified(
      params[:token], purpose: McpApi::ExportLink::VERIFIER_PURPOSE
    )
    key = payload && (payload[:key] || payload["key"])
    binary = key && Rails.cache.read("mcp_export:#{key}")
    return head :not_found unless binary

    filename = payload[:filename] || payload["filename"]
    response.headers["Cache-Control"] = "private, no-store"
    send_data binary, filename:, type: CONTENT_TYPE, disposition: "attachment"
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    head :not_found
  end
end
