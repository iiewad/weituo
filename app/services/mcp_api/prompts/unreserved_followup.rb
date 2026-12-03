module McpApi
  module Prompts
    class UnreservedFollowup < MCP::Prompt
      prompt_name "unreserved_followup"
      title "班级未预留跟进"
      description "针对一个班级，按原因归类未预留学员并给出跟进优先级。"
      arguments [
        MCP::Prompt::Argument.new(
          name: "semester_klass_id", title: "班级 id",
          description: "来自 get_class_reservations 的 semester_klass_id", required: true
        )
      ]

      def self.template(args, server_context: nil)
        klass_id = args[:semester_klass_id] || args["semester_klass_id"]

        MCP::Prompt::Result.new(
          description: "班级未预留跟进",
          messages: [
            MCP::Prompt::Message.new(
              role: "user",
              content: MCP::Content::Text.new(<<~TEXT)
                请分析班级 #{klass_id} 的未预留学员：
                1. 调用 get_unreserved_students，semester_klass_id=#{klass_id}，per_page 用 100，必要时翻页取全；
                2. 按原因归类：下学期未报同科目、已退课/转出、已上课但未达最少次数、已登记预留待分班、暂无下学期；
                3. 对「未报同科目」优先跟进，对「未达次数」核对出勤，对「待分班」无需跟进；
                4. 给出班级层面的建议，并说明数据口径与样本量。
              TEXT
            )
          ]
        )
      end
    end
  end
end
