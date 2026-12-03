module McpApi
  module Tools
    class GetReferralRecords < Base
      tool_name "get_referral_records"
      title "推荐明细"
      description "分页列出老带新推荐明细：推荐人、被推荐学员、双方年级和推荐时间。可按推荐人年级、时间范围、姓名搜索。"
      input_schema(
        properties: {
          period: { type: "string", enum: %w[month quarter year], description: "本月 / 近3个月 / 近12个月；不传为全部" },
          grade_id: { type: "integer", description: "推荐人年级 id" },
          name: { type: "string", description: "推荐人或被推荐学员姓名，模糊匹配" },
          page: { type: "integer", description: "页码，默认 1" },
          per_page: { type: "integer", description: "每页条数，默认 20，最大 100" }
        },
        required: []
      )

      class << self
        def execute(context, period: nil, grade_id: nil, name: nil, page: nil, per_page: nil, **)
          context.require_capability!(:manage_referrals, message: "无权限查看推荐看板")
          data = McpApi::ReferralData.new(context, grade_id:, period:)
          rows, pagination = data.records(name:, page:, per_page:)

          mapped = rows.map do |referral|
            {
              referrer: {
                student_id: referral.referrer_id,
                name: referral.referrer.identity_label,
                grade: referral.referrer.grade&.name
              },
              referred: {
                student_id: referral.referred_id,
                name: referral.referred.identity_label,
                grade: referral.referred.grade&.name
              },
              referred_at: referral.created_at.iso8601
            }
          end

          McpApi::Presenter.payload(
            context,
            { records: mapped },
            filters: { period: data.period, grade_id: data.grade&.id, name: name.presence },
            pagination:
          )
        end
      end
    end
  end
end
