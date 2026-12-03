# 远程 MCP（Streamable HTTP）：客户在 Agent 中通过 Bearer 令牌访问统计报表。
# 只接受令牌，不接受 cookie 会话，避免 CSRF；校区与权限全部由令牌推导。
class McpController < ActionController::API
  wrap_parameters false

  before_action :authenticate_mcp_token!
  before_action :set_no_store

  rate_limit to: 60, within: 1.minute,
    by: -> { @mcp_token&.id || request.remote_ip },
    with: -> {
      render json: {
        jsonrpc: "2.0", id: nil,
        error: { code: -32005, message: "请求过于频繁，请稍后再试" }
      }, status: :too_many_requests
    }

  def create
    @mcp_token.touch_last_used!

    status, headers, body = transport.handle_request(request)
    payload = body.respond_to?(:first) ? body.first : body.to_s

    render plain: payload, status: status, content_type: headers.to_h["content-type"] || "application/json"
  end

  private
    def tool_set
      :reports
    end

    def transport
      MCP::Server::Transports::StreamableHTTPTransport.new(
        McpApi::Server.build(token: @mcp_token, base_url: request.base_url, tool_set:),
        stateless: true,
        serve_subscriptions_listen: false,
        # 仅 Bearer 令牌访问，不使用 cookie，因此按当前请求的 Host 放行；
        # 生产环境的 Host 已由 Rails config.hosts 约束。
        allowed_hosts: [ request.host, request.host_with_port ]
      )
    end

    def set_no_store
      response.headers["Cache-Control"] = "no-store"
    end

    def authenticate_mcp_token!
      raw = request.headers["Authorization"].to_s[/\ABearer\s+(.+)\z/i, 1]
      @mcp_token = McpToken.authenticate(raw)
      return if @mcp_token

      response.headers["WWW-Authenticate"] = 'Bearer realm="weituo-mcp"'
      render json: {
        jsonrpc: "2.0", id: nil,
        error: { code: -32001, message: "无效或已过期的访问令牌" }
      }, status: :unauthorized
    end
end
