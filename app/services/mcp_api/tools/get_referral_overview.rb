module McpApi
  module Tools
    class GetReferralOverview < Base
      tool_name "get_referral_overview"
      title "推荐看板汇总"
      description "老带新推荐的整体情况：推荐总数、推荐人数、本月新增、人均推荐、Top 10 推荐人和被推荐学员的年级分布。可按推荐人年级和时间范围筛选。"
      input_schema(
        properties: {
          period: { type: "string", enum: %w[month quarter year], description: "本月 / 近3个月 / 近12个月；不传为全部" },
          grade_id: { type: "integer", description: "推荐人年级 id" }
        },
        required: []
      )

      class << self
        def execute(context, period: nil, grade_id: nil, **)
          context.require_capability!(:manage_referrals, message: "无权限查看推荐看板")
          data = McpApi::ReferralData.new(context, grade_id:, period:)

          payload = {
            summary: {
              referral_count: data.referral_count,
              referrer_count: data.referrer_count,
              this_month_count: data.this_month_count,
              average_per_referrer: data.average_per_referrer
            },
            top_referrers: data.top_referrers.map do |student|
              {
                student_id: student.id, name: student.identity_label,
                grade: student.grade&.name, count: data.counts_by_referrer[student.id]
              }
            end,
            grade_distribution: data.grade_distribution.map do |grade, count|
              { grade_id: grade.id, grade: grade.name, count: }
            end
          }

          McpApi::Presenter.payload(
            context, payload,
            filters: { period: data.period, grade_id: data.grade&.id }
          )
        end
      end
    end
  end
end
