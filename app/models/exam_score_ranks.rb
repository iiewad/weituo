# 单科排名：只有满分配置里勾选「记单科排名」的 年级 × 科目 才写入 exam_scores.subject_rank。
# 同一科目按学员成绩单上的年级分组排名，同分同名次（1、1、3）。
class ExamScoreRanks
  def initialize(exam:)
    @exam = exam
  end

  # subject_ids 为空时全量重算（配置变更后调用）；否则只重算本次提交的科目
  def recalculate(subject_ids: nil)
    ranked_keys = @exam.exam_full_scores.where(ranked: true).pluck(:grade_id, :subject_id).to_set
    updates = []

    scores_scope(subject_ids).group_by { |row| [ row.exam_record.grade_id, row.subject_id ] }
      .each do |(grade_id, subject_id), group|
        if ranked_keys.include?([ grade_id, subject_id ])
          assign_ranks(group, updates)
        else
          group.each { |row| updates << { id: row.id, subject_rank: nil } if row.subject_rank.present? }
        end
      end

    persist(updates)
  end

  private
    def scores_scope(subject_ids)
      scope = ExamScore.joins(:exam_record)
        .where(exam_records: { exam_id: @exam.id })
        .where.not(score: nil)
        .includes(:exam_record)
      ids = Array(subject_ids).compact
      scope = scope.where(subject_id: ids) if ids.any?
      scope.to_a
    end

    # 一次 UPDATE ... CASE 写入，避免逐行 update 拖慢平板连续提交。
    # 用 Arel 拼 CASE，id 与名次都由 Arel 转义，不把值直接拼进 SQL 字符串。
    def persist(updates)
      return if updates.empty?

      rank_case = Arel::Nodes::Case.new(ExamScore.arel_table[:id])
      updates.each { |update| rank_case.when(update[:id].to_i).then(update[:subject_rank]) }
      rank_case.else(nil)

      ExamScore.where(id: updates.map { |update| update[:id] })
        .update_all(subject_rank: rank_case)
    end

    def assign_ranks(group, updates)
      previous_score = nil
      current_rank = 0

      group.sort_by { |row| -row.score.to_d }.each_with_index do |row, index|
        if previous_score.nil? || row.score.to_d != previous_score
          current_rank = index + 1
          previous_score = row.score.to_d
        end
        updates << { id: row.id, subject_rank: current_rank } unless row.subject_rank == current_rank
      end
    end
end
