# 新建/编辑年级主任后，异步把当前学期匹配的班级归到该主任名下。
# 放在 job 里避免用户保存请求被大量班级 update_all 拖慢；job 内部按用户最新授权重新计算，重复执行也安全。
# 每次执行对应一条 GradeDirectorSyncRun，用户管理页据此展示状态并在失败后重试。
class GradeDirectorClassAssignmentJob < ApplicationJob
  queue_as :default
  retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

  def perform(run_id)
    run = GradeDirectorSyncRun.find_by(id: run_id)
    return if run.nil?

    user = User.find_by(id: run.user_id)
    school = School.find_by(id: run.params["school_id"])
    if user.blank? || school.blank?
      run.succeed!
      return
    end

    run.start!
    assigned = user.assign_current_semester_klasses!(school:, actor: run.actor)
    run.succeed!
    Rails.logger.info(
      "[GradeDirectorClassAssignmentJob] user=#{user.id} school=#{school.id} assigned=#{assigned}"
    )
  rescue => error
    run&.fail!(error)
    raise
  end
end
