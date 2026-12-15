module SemesterScheduling
  # 学期交替排课：按「班级卡片口径」独立聚合计算来源班预留率。
  # 分母 = 来源班 KlassStudent.active.where(status: "in")；分子 = 分母学员中目标学期同科目有 Reservation 的人数
  # （按 [subject_id, student_id] 去重，不限定来源班、不区分 paid、不应用排除名单）。
  # 不调用 GradeReport / StatementReport 的报表口径。
  class RateQuery
    Result = Struct.new(
      :klass, :active_count, :reserved_count, :rate, :rate_text, :qualified,
      :pending_count, :generated_count, :paid_count, :target_reservation_count,
      :copied_klass_id, :copied_klass_name, :copied_active_count,
      keyword_init: true
    ) do
      def zero_active?
        active_count.to_i.zero?
      end

      def below_threshold?
        active_count.to_i.positive? && !qualified
      end
    end

    def initialize(campuse:, source_semester:, target_semester:, klasses:, threshold:, thresholds: {})
      @campuse = campuse
      @source_semester = source_semester
      @target_semester = target_semester
      @klasses = Array(klasses)
      @threshold = threshold.to_i
      # 年级 / 科目 / 班型维度阈值（ReserveRateRule.threshold_map），未命中用 threshold 兜底
      @thresholds = thresholds || {}
    end

    def results
      @results ||= compute
    end

    def fetch(klass_or_id)
      id = klass_or_id.respond_to?(:id) ? klass_or_id.id : klass_or_id.to_i
      results[id]
    end

    private
      def compute
        return {} if @klasses.empty? || @target_semester.blank?

        source_ids = @klasses.map(&:id)
        copied_rows = copied_target_rows(source_ids)
        copied_by_source = {}
        copied_rows.each do |row|
          copied_by_source[row[:source_id]] ||= row
        end

        source_pairs = active_pairs(source_ids)
        copied_ids = copied_rows.map { |row| row[:id] }
        copied_pairs = copied_ids.any? ? active_pairs(copied_ids) : []

        active_students_by_source = Hash.new { |hash, key| hash[key] = [] }
        source_pairs.each { |klass_id, student_id| active_students_by_source[klass_id] << student_id }
        active_by_copied = Hash.new(0)
        copied_pairs.each { |klass_id, _student_id| active_by_copied[klass_id] += 1 }

        reservation_rows = target_reservation_rows(source_ids, active_students_by_source.values.flatten.uniq)
        reserved_pairs = {}
        reservation_rows.each { |row| reserved_pairs[[ row[:subject_id], row[:student_id] ]] = true }

        aux_by_source = Hash.new { |hash, key| hash[key] = { pending: 0, generated: 0, paid: 0, total: 0 } }
        reservation_rows.each do |row|
          source_id = row[:source_klass_id]
          next unless source_id && source_ids.include?(source_id)

          bucket = aux_by_source[source_id]
          bucket[:total] += 1
          bucket[:pending] += 1 if row[:semester_klass_id].nil?
          bucket[:generated] += 1 if row[:semester_klass_id].present?
          bucket[:paid] += 1 if row[:paid]
        end

        @klasses.each_with_object({}) do |klass, memo|
          active_ids = active_students_by_source[klass.id]
          active_count = active_ids.size
          reserved_count = active_ids.count { |student_id| reserved_pairs.key?([ klass.subject_id, student_id ]) }
          rate = active_count.zero? ? 0.0 : reserved_count.to_f / active_count
          copied = copied_by_source[klass.id]
          aux = aux_by_source[klass.id]
          threshold = @thresholds[klass.id] || @threshold

          memo[klass.id] = Result.new(
            klass: klass,
            active_count: active_count,
            reserved_count: reserved_count,
            rate: rate,
            rate_text: format("%.1f%%", rate * 100),
            qualified: active_count.positive? && (reserved_count * 100 >= threshold * active_count),
            pending_count: aux[:pending],
            generated_count: aux[:generated],
            paid_count: aux[:paid],
            target_reservation_count: aux[:total],
            copied_klass_id: copied&.dig(:id),
            copied_klass_name: copied ? copied_klass_name(copied) : nil,
            copied_active_count: copied ? active_by_copied[copied[:id]] : 0
          )
        end
      end

      def copied_target_rows(source_ids)
        SemesterKlass.where(
          semester_id: @target_semester.id, campuse_id: @campuse.id, source_semester_klass_id: source_ids
        ).joins(:grade, :subject).order(:id).pluck(
          :id, :source_semester_klass_id, :grade_id, :subject_id, :genre, :phase, :seq,
          "grades.level", "subjects.name"
        ).map do |id, source_id, grade_id, subject_id, genre, phase, seq, grade_level, subject_name|
          {
            id: id, source_id: source_id, grade_id: grade_id, subject_id: subject_id, genre: genre,
            phase: phase, seq: seq, grade_level: grade_level, subject_name: subject_name
          }
        end
      end

      def copied_klass_name(row)
        genre_char = SemesterKlass::GENRE_MAP_REVERSE[row[:genre]].to_s[0].to_s
        phase_prefix = SemesterKlass::PHASE_PREFIX.fetch(row[:phase], SemesterKlass::PHASE_PREFIX[1])
        "#{phase_prefix}#{row[:grade_level]}#{row[:subject_name].to_s[0]}#{genre_char}#{row[:seq]}"
      end

      def active_pairs(klass_ids)
        KlassStudent.active.where(semester_klass_id: klass_ids, status: "in")
          .pluck(:semester_klass_id, :student_id)
      end

      def target_reservation_rows(source_ids, student_ids)
        scope = Reservation.where(semester_id: @target_semester.id)
        if student_ids.any?
          scope = scope.where(
            "reservations.source_semester_klass_id IN (:source_ids) OR reservations.student_id IN (:student_ids)",
            source_ids: source_ids, student_ids: student_ids
          )
        else
          scope = scope.where(source_semester_klass_id: source_ids)
        end
        scope.pluck(:subject_id, :student_id, :paid, :source_semester_klass_id, :semester_klass_id).map do |subject_id, student_id, paid, source_klass_id, semester_klass_id|
          {
            subject_id: subject_id, student_id: student_id, paid: paid,
            source_klass_id: source_klass_id, semester_klass_id: semester_klass_id
          }
        end
      end
  end
end
