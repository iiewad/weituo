class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :mcp_tokens, dependent: :destroy

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  has_many :user_campuses, dependent: :destroy
  has_many :campuses, through: :user_campuses
  accepts_nested_attributes_for :user_campuses, allow_destroy: true,
    reject_if: ->(attributes) { attributes["campuse_id"].blank? }
  # normalizes :email_address, with: ->(e) { e.strip.downcase }
  def subjects_by_campuse(campuse_id)
    return Subject.none unless valid_campuse_grant?(campuse_id)

    campuse = Campuse.find(campuse_id)
    Subject.where(id: campuse.grade_subjects.select(:subject_id))
  end

  def grade_ids_by_campuse(campuse_id)
    return [] unless valid_campuse_grant?(campuse_id)

    Array(user_campuses.find_by(campuse_id:)&.grade_ids)
  end

  def grades_by_campuse(campuse_id)
    Grade.where(
      id: grade_ids_by_campuse(campuse_id)
    )
  end

  def has_role_by_campuse_id(campuse_id, role)
    user_campuses.where(campuse_id:).collect(&:role).include?(role)
  end

  def grade_director_by_campuse_id?(campuse_id)
    has_role_by_campuse_id(campuse_id, "grade_director")
  end

  def genre_ids_by_campuse(campuse_id)
    return [] unless valid_campuse_grant?(campuse_id)

    Array(user_campuses.find_by(campuse_id:)&.genre_ids)
  end

  # 新建/编辑年级主任后，把每个授权校区当前学期中「年级 + 班型」都匹配的班级
  # 自动归到该主任名下（grade_director_id）；学员管理人仍按最高班型动态计算。
  # school 用于限制只处理当前学校的管理授权，避免编辑本校用户时改到其他学校的班级。
  def assign_current_semester_klasses!(school: nil, actor: nil)
    GradeDirectorClassOwnership.assign_current_semester!(self, school:, actor:)
  end

  # 登录密码是账号级（跨校区、跨学校共用），只要在任一校区有 admin 角色，
  # 就按超级管理员对待：其他管理员不能重置其密码，只能由本人自助修改。
  def super_admin?
    user_campuses.any? { |user_campuse| user_campuse.role == "admin" }
  end

  def archived?
    archived_at.present?
  end

  # 存档：账号离职后封存，清除登录态并保留历史数据；年级主任授权会释放，
  # 避免已存档账号继续占用（校区 + 年级 + 班型）slot，恢复后需重新授权。
  def archive!
    transaction do
      user_campuses.grade_directors.destroy_all
      update!(archived_at: Time.current)
      sessions.destroy_all
    end
  end

  def restore!
    update!(archived_at: nil)
  end

  private
    # 有校区授权但没有有效角色时不暴露该校区任何年级/科目数据。
    def valid_campuse_grant?(campuse_id)
      grant = user_campuses.find_by(campuse_id:)
      grant && UserCampuse::ROLES.key?(grant.role&.to_sym)
    end
end
