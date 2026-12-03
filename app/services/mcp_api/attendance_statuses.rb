module McpApi
  # Attendance.status 是整数 enum，group/pluck 可能返回整数；统一转成业务字符串。
  module AttendanceStatuses
    LABELS = {
      "normal" => "正常", "absent" => "缺课", "personal_leave" => "事假",
      "sick_leave" => "病假", "filled" => "补课", "quit" => "退课",
      "transfer" => "转出", "transfer_in" => "转入"
    }.freeze

    module_function

    def key(value)
      value.is_a?(Integer) ? Attendance.statuses.key(value) : value.to_s
    end

    def normalize(counts)
      counts.each_with_object({}) { |(status, count), memo| memo[key(status)] = count }
    end

    def label(status)
      LABELS[key(status)] || key(status)
    end
  end
end
