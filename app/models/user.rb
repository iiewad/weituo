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

  def grade_director_by_campuse_id?(campuse_id)
    has_role_by_campuse_id(campuse_id, "grade_director")
  end

  def genre_ids_by_campuse(campuse_id)
    user_campuses.where(campuse_id:).pluck(:genre_ids).flatten.compact
  end

  # 新建/编辑年级主任后，把每个授权校区当前学期中「年级 + 班型」都匹配的班级
  # 自动归到该主任名下（created_by）；学员管理人仍按最高班型动态计算。
  # school 用于限制只处理当前学校的管理授权，避免编辑本校用户时改到其他学校的班级。
  # 返回本次新分配的班级数，已属于该主任的班级不重复处理。
  def assign_current_semester_klasses!(school: nil)
    return 0 if archived?

    grants = UserCampuse.grade_directors.where(user_id: id)
    grants = grants.where(school_id: school.id) if school
    grants.sum do |user_campuse|
      semester = Semester.current(user_campuse.campuse_id)
      grade_ids = Array(user_campuse.grade_ids).map(&:to_i)
      genre_ids = Array(user_campuse.genre_ids)
      next 0 if semester.nil? || grade_ids.empty? || genre_ids.empty?

      SemesterKlass.where(
        campuse_id: user_campuse.campuse_id,
        semester_id: semester.id,
        grade_id: grade_ids,
        genre: genre_ids
      ).where("created_by_id IS NULL OR created_by_id <> ?", id)
        .update_all(created_by_id: id, updated_at: Time.current)
    end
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
end
