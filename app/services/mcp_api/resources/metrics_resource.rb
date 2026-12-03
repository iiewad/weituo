module McpApi
  module Resources
    class MetricsResource < MCP::Resource
      uri "weituo://metrics"
      resource_name "metrics"
      title "统计口径字典"
      description "统计报表的指标定义：科次去重、预留判定、分类学期、排除名单与班型归并。"
      mime_type "application/json"

      def self.contents(server_context: nil)
        [ MCP::Resource::TextContents.new(
          uri: "weituo://metrics",
          mime_type: "application/json",
          text: JSON.pretty_generate({
            version: 1,
            reserve_min_attendances_note: "校区最少上课次数由 get_context 返回，预留判定使用该值。",
            definitions: McpApi::Metrics::DEFINITIONS
          })
        ) ]
      end
    end
  end
end
