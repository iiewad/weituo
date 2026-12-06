# 一次成绩提交：校验学员填写的各科分数/满分与排名，并写入或覆盖该学员的成绩单。
# 平板收集页与后台修正共用，保证两条入口的口径一致。
class ExamScoreSubmission
  attr_reader :exam, :student, :errors, :record

  def initialize(exam:, student:, rows: {}, class_rank: nil, grade_rank: nil)
    @exam = exam
    @student = student
    @rows = rows || {}
    @errors = []
    @class_rank = parse_rank(class_rank, "班级排名")
    @grade_rank = parse_rank(grade_rank, "年级排名")
    @valid_rows = {}
  end

  def save
    validate_rows
    @errors.uniq!
    return false if @errors.any?

    ExamRecord.transaction do
      @record = ExamRecord.find_or_initialize_by(exam: exam, student: student)
      # 年级只在首次录入时快照，之后学员升年级不影响历史成绩的归属
      @record.grade_id ||= student.grade_id
      @record.class_rank = @class_rank
      @record.grade_rank = @grade_rank
      @record.save!

      keep_ids = @valid_rows.map do |subject_id, values|
        row = @record.exam_scores.find_or_initialize_by(subject_id: subject_id)
        row.update!(
          score: values[:score], full_score: values[:full_score],
          converted_score: converted_score(values),
          converted_full_score: values[:converted_full_score]
        )
        row.id
      end

      # 清空某科提交等于删除该科成绩，避免留下上一次的旧分数
      scope = ExamScore.where(exam_record_id: @record.id)
      scope = scope.where.not(id: keep_ids) if keep_ids.any?
      scope.delete_all
    end

    true
  rescue ActiveRecord::RecordInvalid => e
    @errors.concat(e.record.errors.full_messages)
    false
  rescue ActiveRecord::RecordNotUnique
    @errors << "提交冲突，请重新打开该学员再提交"
    false
  end

  private
    def validate_rows
      subject_ids = exam.campuse.subjects.pluck(:id).to_set
      locked = exam.full_scores_configured?
      # 已录入过的成绩单以快照年级为准：学员中途升年级后仍按原年级的满分
      grade_id = ExamRecord.find_by(exam: exam, student: student)&.grade_id || student.grade_id
      # 该年级的录入满分与折算满分一次取出，避免逐科查询
      defaults = if locked
        exam.exam_full_scores.where(grade_id: grade_id)
          .pluck(:subject_id, :full_score, :converted_full_score).index_by(&:first)
      else
        {}
      end

      @rows.each do |raw_subject_id, values|
        subject_id = raw_subject_id.to_i
        next unless subject_ids.include?(subject_id)
        next unless values.is_a?(Hash) || values.is_a?(ActionController::Parameters)

        raw_score = values[:score].to_s.strip

        if locked
          # 有默认满分配置时，满分只认考试配置，提交上来的满分一律忽略；
          # 未配置的年级/科目本次不收集，直接跳过
          default = defaults[subject_id]
          next if default.nil? || raw_score.blank?

          raw_full = default[1].to_s
        else
          raw_full = values[:full_score].to_s.strip
          next if raw_score.blank? && raw_full.blank?

          if raw_score.blank? || raw_full.blank?
            @errors << "请填写完整分数与满分"
            next
          end
        end

        score = decimal(raw_score)
        full_score = decimal(raw_full)

        if score.nil? || full_score.nil?
          @errors << "分数与满分必须是数字"
        elsif score.negative?
          @errors << "分数不能为负数"
        elsif full_score <= 0
          @errors << "满分必须大于 0"
        elsif score > full_score
          @errors << "分数不能大于满分"
        else
          @valid_rows[subject_id] = {
            score: score, full_score: full_score,
            converted_full_score: locked ? default[2] : nil
          }
        end
      end

      @errors << "请至少填写一科成绩" if @valid_rows.empty?
    end

    def decimal(value)
      BigDecimal(value.to_s, exception: false)
    end

    # 按第一个满分录入，折算成第二个满分制下的成绩（保留 2 位小数）
    def converted_score(values)
      full = values[:full_score]
      converted_full = values[:converted_full_score]
      return nil if full.blank? || full.zero? || converted_full.blank?

      (values[:score] * converted_full / full).round(2)
    end

    def parse_rank(value, label)
      raw = value.to_s.strip
      return nil if raw.blank?

      number = Integer(raw, exception: false)
      return number if number&.positive?

      @errors << "#{label}必须是正整数"
      nil
    end
end
