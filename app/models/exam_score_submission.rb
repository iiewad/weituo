# 一次成绩提交：校验学员填写的各科分数/满分与排名，并写入或覆盖该学员的成绩单。
# 平板收集页与后台修正共用，保证两条入口的口径一致。
class ExamScoreSubmission
  attr_reader :exam, :student, :errors, :record

  # replace_missing: 表单提交（默认）会删除表格里清空的科目；批量导入只改填了分数的科目，保留其他科目。
  # enqueue_rank: 批量导入统一在最后重算一次名次，避免逐行入队。
  def initialize(exam:, student:, rows: {}, total_score: nil, grade_rank: nil, lock_token: nil,
    replace_missing: true, enqueue_rank: true)
    @exam = exam
    @student = student
    @rows = rows || {}
    @lock_token = lock_token.to_s.strip
    @replace_missing = replace_missing
    @enqueue_rank = enqueue_rank
    @errors = []
    @total_score = parse_total_score(total_score)
    @grade_rank = parse_rank(grade_rank, "年级排名")
    @valid_rows = {}
  end

  def save
    validate_rows
    @errors.uniq!
    return false if @errors.any?

    removed_subject_ids = []
    conflict = false

    ExamRecord.transaction do
      # 锁住该学员的成绩单：学员提交与老师修正并发时，后到的一方拿到的是最新版本
      @record = ExamRecord.lock.find_or_initialize_by(exam: exam, student: student)
      if stale_lock?
        @errors << "该学员成绩刚被其他人修改，请刷新后重试"
        conflict = true
        raise ActiveRecord::Rollback
      end
      # 年级只在首次录入时快照，之后学员升年级不影响历史成绩的归属
      @record.grade_id ||= student.grade_id
      @record.total_score = @total_score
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

      # 清空某科提交等于删除该科成绩，避免留下上一次的旧分数；
      # 批量导入只更新填了分数的科目，未填的科目保持原值
      if @replace_missing
        scope = ExamScore.where(exam_record_id: @record.id)
        scope = scope.where.not(id: keep_ids) if keep_ids.any?
        # 被清空的科目也要重算：少一个人，后面同学的名次要前移
        removed_subject_ids = scope.pluck(:subject_id)
        scope.delete_all
      end
      # 只改科目分数时成绩单本身没有变更，手动更新版本，让并发提交能识别出冲突
      @record.touch
    end

    return false if conflict

    # 名次重算是批量写入，放后台等 Solid Queue 处理，不阻塞平板提交
    if @enqueue_rank && exam.exam_full_scores.where(ranked: true).exists?
      ExamScoreRankJob.perform_later(exam.id, @valid_rows.keys | removed_subject_ids)
    end
    true
  rescue ActiveRecord::RecordInvalid => e
    @errors.concat(e.record.errors.full_messages)
    false
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked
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

    # 版本令牌：表单打开时的 updated_at，和数据库不一致说明有人刚改过这张成绩单
    def stale_lock?
      @record.persisted? && @lock_token.present? && @record.updated_at.iso8601(6) != @lock_token
    end

    # 总分是学员自己填的（可选），不做分数相加
    def parse_total_score(value)
      raw = value.to_s.strip
      return nil if raw.blank?

      number = decimal(raw)
      if number.nil?
        @errors << "总分必须是数字"
        nil
      elsif number.negative?
        @errors << "总分不能为负数"
        nil
      else
        number
      end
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
