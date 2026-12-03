# 运营数据 MCP：推荐、学员、班级、考勤、预留明细与排除名单；与 /mcp 共用令牌和审计。
class McpOperationsController < McpController
  private
    def tool_set
      :operations
    end
end
