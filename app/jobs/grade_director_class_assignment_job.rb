# 新建/编辑年级主任后，异步把当前学期匹配的班级归到该主任名下。
# 放在 job 里避免用户保存请求被大量班级 update_all 拖慢；job 内部按用户最新授权重新计算，重复执行也安全。
class GradeDirectorClassAssignmentJob < ApplicationJob
  queue_as :default
  retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

  def perform(user_id, school_id)
    user = User.find_by(id: user_id)
    school = School.find_by(id: school_id)
    return if user.blank? || school.blank?

    assigned = user.assign_current_semester_klasses!(school:)
    Rails.logger.info(
      "[GradeDirectorClassAssignmentJob] user=#{user.id} school=#{school.id} assigned=#{assigned}"
    )
  end
end
