module McpApi
  module Tools
    class ExportReferralReport < Base
      tool_name "export_referral_report"
      title "导出推荐看板"
      description "导出推荐看板 xlsx（推荐汇总 + 推荐明细），返回 15 分钟内有效的签名下载链接。筛选条件与推荐看板一致。"
      input_schema(
        properties: {
          period: { type: "string", enum: %w[month quarter year], description: "本月 / 近3个月 / 近12个月；不传为全部" },
          grade_id: { type: "integer", description: "推荐人年级 id" },
          name: { type: "string", description: "推荐人或被推荐学员姓名，模糊匹配" }
        },
        required: []
      )

      CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

      class << self
        def execute(context, period: nil, grade_id: nil, name: nil, **)
          context.require_capability!(:manage_referrals, message: "无权限查看推荐看板")
          context.require_capability!(:export_reports, message: "无权限导出报表")

          data = McpApi::ReferralData.new(context, grade_id:, period:)
          records = data.export_records(name:)
          binary = ReferralSheet.new(
            campuse: context.campuse,
            filter_summary: data.filter_summary,
            referral_count: data.referral_count,
            referrer_count: data.referrer_count,
            this_month_count: data.this_month_count,
            average_per_referrer: data.average_per_referrer,
            top_referrers: data.top_referrers,
            counts_by_referrer: data.counts_by_referrer,
            grade_distribution: data.grade_distribution,
            records:,
            name_query: name.to_s.strip.presence
          ).to_xlsx

          link = McpApi::ExportLink.create(
            context, binary:,
            filename: "推荐看板-#{context.campuse.name}.xlsx",
            content_type: CONTENT_TYPE
          )

          McpApi::Presenter.payload(
            context, link,
            filters: { period: data.period, grade_id: data.grade&.id, name: name.presence }
          )
        end
      end
    end
  end
end
