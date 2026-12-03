module McpApi
  # 推荐看板的只读计算：与 Admin::ReferralsController 保持同一口径。
  class ReferralData
    PERIODS = { "month" => "本月", "quarter" => "近3个月", "year" => "近12个月" }.freeze

    attr_reader :referrals, :grade, :period

    def initialize(context, grade_id: nil, period: nil)
      @context = context
      @grades = context.user.grades_by_campuse(context.campuse.id).order(:level)
      student_ids = Student.active.where(campuse_id: context.campuse.id, grade_id: @grades.ids).select(:id)
      @referrals = StudentReferral.where(referrer_id: student_ids, referred_id: student_ids)

      @grade = @grades.find_by(id: grade_id) if grade_id.present?
      if @grade
        @referrals = @referrals.where(
          referrer_id: Student.active.where(grade_id: @grade.id).select(:id)
        )
      end

      @period = PERIODS.key?(period.to_s) ? period.to_s : nil
      @referrals = @referrals.where(created_at: period_start(@period)..) if @period
    end

    def referral_count
      referrals.count
    end

    def referrer_count
      referrals.distinct.count(:referrer_id)
    end

    def this_month_count
      referrals.where(created_at: Time.current.beginning_of_month..).count
    end

    def average_per_referrer
      return 0 if referrer_count.zero?

      (referral_count.to_f / referrer_count).round(1)
    end

    def counts_by_referrer
      @counts_by_referrer ||= referrals.group(:referrer_id).count
    end

    def top_referrers(limit: 10)
      Student.where(id: counts_by_referrer.keys)
        .includes(:grade)
        .sort_by { |student| [ -counts_by_referrer[student.id], student.name ] }
        .first(limit)
    end

    def grade_distribution
      referred_counts = Student.where(id: referrals.select(:referred_id)).group(:grade_id).count
      @grades.filter_map do |grade|
        count = referred_counts[grade.id].to_i
        [ grade, count ] if count.positive?
      end
    end

    def records(name: nil, page: nil, per_page: nil)
      rows = filtered_scope(name).order(created_at: :desc).includes(referrer: :grade, referred: :grade).to_a
      McpApi::Presenter.paginate(rows, page:, per_page:)
    end

    def export_records(name: nil)
      filtered_scope(name).order(created_at: :desc).includes(referrer: :grade, referred: :grade)
    end

    def filter_summary
      parts = []
      parts << "推荐人年级：#{grade.name}" if grade
      parts << "时间范围：#{PERIODS[period]}" if period
      parts.empty? ? "全部推荐" : parts.join(" · ")
    end

    private
      def filtered_scope(name)
        scope = referrals
        query = name.to_s.strip.presence
        return scope unless query

        matched_ids = Student.active.where(campuse_id: @context.campuse.id)
          .where("name LIKE ?", "%#{Student.sanitize_sql_like(query)}%")
          .select(:id)
        scope.where(referrer_id: matched_ids).or(scope.where(referred_id: matched_ids))
      end

      def period_start(period)
        case period
        when "month" then Time.current.beginning_of_month
        when "quarter" then 3.months.ago.beginning_of_month
        when "year" then 12.months.ago.beginning_of_month
        end
      end
  end
end
