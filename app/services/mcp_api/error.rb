module McpApi
  class Error < StandardError
    attr_reader :code

    def initialize(message, code: "invalid_request")
      super(message)
      @code = code
    end
  end
end
