module McpApi
  module Tools
    class Base < MCP::Tool
      class << self
        def call(server_context:, **args)
          semester_id = args.delete(:semester_id)
          context = McpApi::Context.new(server_context[:mcp_token], semester_id:, base_url: server_context[:base_url])
          payload = execute(context, **args)
          MCP::Tool::Response.new([ { type: "text", text: JSON.pretty_generate(payload) } ])
        rescue McpApi::Error => e
          failure(e.message)
        rescue ActiveRecord::RecordNotFound
          failure("数据不存在或无权访问")
        end

        def execute(_context, **)
          raise NotImplementedError, "#{name} 未实现 execute"
        end

        def failure(message)
          MCP::Tool::Response.new(
            [ { type: "text", text: JSON.generate({ error: message }) } ],
            error: true
          )
        end
      end
    end
  end
end
