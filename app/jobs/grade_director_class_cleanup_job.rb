# 年级主任授权移除/收窄后，异步清除该主任在已移除范围内的班级归属（grade_director_id）。
# created_by_id 保留为创建人审计；job 执行时会再次核对当前授权，避免授权刚被重新加回时误清。
class GradeDirectorClassCleanupJob < ApplicationJob
  queue_as :default
  retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

  def perform(run_id)
    run = GradeDirectorSyncRun.find_by(id: run_id)
    return if run.nil?

    user = User.find_by(id: run.user_id)
    removed_pairs = Array(run.params["removed_pairs"])
    if user.blank? || removed_pairs.empty?
      run.succeed!
      return
    end

    run.start!
    cleared = GradeDirectorClassOwnership.clear!(user, removed_pairs, actor: run.actor)
    run.succeed!
    Rails.logger.info(
      "[GradeDirectorClassCleanupJob] user=#{user.id} cleared=#{cleared}"
    )
  rescue => error
    run&.fail!(error)
    raise
  end
end
