# 定期清理 MCP 调用审计，避免 mcp_calls 无限增长。
class McpCallCleanupJob < ApplicationJob
  queue_as :default

  RETENTION = 90.days

  def perform(older_than: RETENTION)
    McpCall.where(created_at: ...older_than.ago).delete_all
  end
end
