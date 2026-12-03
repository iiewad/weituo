# MCP 调用审计：只记录工具调用，不记录返回内容或学员明细。
MCP.configure do |config|
  config.instrument_server_context = true

  config.instrumentation_callback = lambda do |data|
    next unless data[:method] == "tools/call" && data[:tool_name]

    server_context = data[:server_context]
    token = server_context.is_a?(Hash) ? server_context[:mcp_token] : nil
    next unless token.is_a?(McpToken)

    McpCall.record!(
      token:,
      tool: data[:tool_name],
      status: data[:error] ? "error" : "ok",
      duration_ms: (data[:duration].to_f * 1000).round,
      error_message: data[:error]
    )
  end

  config.exception_reporter = lambda do |exception, _server_context|
    Rails.logger.error("[MCP] #{exception.class}: #{exception.message}")
    Sentry.capture_exception(exception) if defined?(Sentry)
  end
end
