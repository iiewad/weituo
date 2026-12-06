# 单科排名是批量写 exam_scores.subject_rank 的副作用，放后台避免拖慢平板提交与配置保存。
# subject_ids 为空表示全量重算（配置变更后调用）；否则只重算本次提交涉及的科目。
class ExamScoreRankJob < ApplicationJob
  queue_as :default

  # 同一考试串行重算：全量 job 与提交产生的局部 job 不并行，避免旧快照覆盖新名次
  limits_concurrency to: 1, key: ->(exam_id, *) { "exam_score_rank_#{exam_id}" }

  # 重算幂等，遇到并发写入死锁重试即可
  retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

  def perform(exam_id, subject_ids = nil)
    exam = Exam.find_by(id: exam_id)
    return if exam.blank?

    ExamScoreRanks.new(exam: exam).recalculate(subject_ids: subject_ids)
  end
end
