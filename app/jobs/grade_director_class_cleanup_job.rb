# 年级主任授权移除/收窄后，异步清除该主任在已移除范围内的班级归属。
# 只处理 created_by_id 为该用户的班级；job 执行时会再次核对当前授权，避免授权刚被重新加回时误清。
class GradeDirectorClassCleanupJob < ApplicationJob
  queue_as :default
  retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

  def perform(user_id, removed_pairs)
    user = User.find_by(id: user_id)
    return if user.blank? || removed_pairs.blank?

    covered = UserCampuse.grade_director_pairs(user.id, active_users_only: true)
    removed_pairs.each do |pair|
      campuse_id = pair["campuse_id"].to_i
      grade_id = pair["grade_id"].to_i
      genre = pair["genre"].to_s
      next if covered.include?([ campuse_id, grade_id, genre ])

      SemesterKlass.where(
        campuse_id:, grade_id:, genre:, created_by_id: user.id
      ).update_all(created_by_id: nil, updated_at: Time.current)
    end
  end
end
