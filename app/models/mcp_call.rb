# MCP 调用审计：只记录工具名、状态、耗时与错误，不记录返回内容。
class McpCall < ApplicationRecord
  belongs_to :mcp_token, optional: true

  validates :tool, presence: true, length: { maximum: 100 }
  validates :status, presence: true, inclusion: { in: %w[ok error] }

  def self.record!(token:, tool:, status:, duration_ms: nil, error_message: nil)
    create!(
      mcp_token: token, tool: tool.to_s.first(100), status:,
      duration_ms:, error_message: error_message.to_s.first(500).presence
    )
  rescue StandardError => e
    Rails.logger.warn("MCP 调用记录失败：#{e.class}: #{e.message}")
  end
end
