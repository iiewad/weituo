class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  has_many :user_campuses, dependent: :destroy
  has_many :campuses, through: :user_campuses
  accepts_nested_attributes_for :user_campuses, allow_destroy: true,
    reject_if: ->(attributes) { attributes["campuse_id"].blank? }
  # normalizes :email_address, with: ->(e) { e.strip.downcase }
  def subjects_by_campuse(campuse_id)
    campuse = Campuse.find(campuse_id)
    Subject.where(id: campuse.grade_subjects.select(:subject_id))
  end

  def grade_ids_by_campuse(campuse_id)
    user_campuses.where(campuse_id: campuse_id).pluck(:grade_ids).flatten
  end

  def grades_by_campuse(campuse_id)
    Grade.where(
      id: grade_ids_by_campuse(campuse_id)
    )
  end

  def has_role_by_campuse_id(campuse_id, role)
    user_campuses.where(campuse_id:).collect(&:role).include?(role)
  end

  # 登录密码是账号级（跨校区、跨学校共用），只要在任一校区有 admin 角色，
  # 就按超级管理员对待：其他管理员不能重置其密码，只能由本人自助修改。
  def super_admin?
    user_campuses.any? { |user_campuse| user_campuse.role == "admin" }
  end

  def archived?
    archived_at.present?
  end

  # 存档：账号离职后封存，清除登录态并保留校区授权与历史数据；恢复后可继续使用。
  def archive!
    transaction do
      update!(archived_at: Time.current)
      sessions.destroy_all
    end
  end

  def restore!
    update!(archived_at: nil)
  end
end
