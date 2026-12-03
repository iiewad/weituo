module McpApi
  module Prompts
    class RenewalAnalysis < MCP::Prompt
      prompt_name "renewal_analysis"
      title "续报率与未预留分析"
      description "按固定步骤分析统计学期的续报率、薄弱年级/科目与班级未预留原因。"
      arguments [
        MCP::Prompt::Argument.new(
          name: "semester_id", title: "学期 id",
          description: "统计学期 id；不填使用当前学期", required: false
        )
      ]

      def self.template(args, server_context: nil)
        semester_id = args[:semester_id] || args["semester_id"]
        target = semester_id.present? ? "semester_id=#{semester_id}" : "不传 semester_id（默认当前学期）"

        MCP::Prompt::Result.new(
          description: "续报率分析步骤",
          messages: [
            MCP::Prompt::Message.new(
              role: "user",
              content: MCP::Content::Text.new(<<~TEXT)
                请分析统计报表的续报情况（#{target}）。按以下步骤：
                1. 调用 get_context，确认校区、学期、授权年级和 reserve_min_attendances；
                2. 调用 get_report_summary，记录整体基数（科次）、实际预留（科次）、预留率与各年级行；
                3. 调用 get_report_breakdown（dimension 先用 grade，再按需用 subject），定位低于均值的年级/科目；
                4. 调用 get_class_reservations，按预留率从低到高找出重点班级；
                5. 对重点班级调用 get_unreserved_students，把未预留原因按「未报同科 / 已退课转出 / 未达次数 / 已登记待分班 / 暂无下学期」归类；
                6. 如需补充生源情况，调用 get_reservation_pipeline。
                回答时写清分子、分母、统计学期和分类学期；不要把科次预留数与去重人数混用。
              TEXT
            )
          ]
        )
      end
    end
  end
end
