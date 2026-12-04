class UserCampuse < ApplicationRecord
  belongs_to :school
  belongs_to :user
  belongs_to :campuse
  has_many :grade_director_scopes, dependent: :delete_all

  ROLES = {
    admin: "超级管理员",
    manager: "管理员",
    grade_director: "年级主任"
  }.freeze

  scope :grade_directors, -> { where(role: "grade_director") }
  # 学员「管理人」：管理员与年级主任都按年级 + 班型归属学员
  scope :student_managers, -> { where(role: %w[grade_director manager]) }

  validates :campuse_id, uniqueness: { scope: :user_id }
  validates :role, presence: true, inclusion: { in: ROLES.keys.map(&:to_s) }
  validate :grade_director_scope_present, if: :grade_director?
  validate :manager_genres_valid, if: :student_manager?
  validate :manager_slot_available, if: :student_manager?

  before_validation :fill_school_from_campuse
  before_validation :clear_genre_ids_for_other_roles

  after_save :sync_grade_director_scopes
  after_create :log_grade_director_grant_added, if: :grade_director?
  after_update :log_grade_director_grant_changes, if: :grade_director_scope_changed?
  after_destroy :log_grade_director_grant_removed, if: :grade_director?

  def role_label
    ROLES[role&.to_sym] || role.presence || "未设置"
  end

  def grade_director?
    role == "grade_director"
  end

  def student_manager?
    grade_director? || role == "manager"
  end

  # 表单提交的多选年级会带上空字符串，统一存成整数数组
  def grade_ids=(value)
    super(Array(value).reject(&:blank?).map(&:to_i).uniq)
  end

  # 班型授权只对管理员与年级主任生效，存班型代码（TG / JY / XZ / XQ / CC）
  def genre_ids=(value)
    super(Array(value).reject(&:blank?).map(&:to_s).uniq)
  end

  # 把班级归属人（年级主任 / 管理员）授权展开为「校区 + 年级 + 班型」三元组，
  # 供授权变更比较与班级归属分配 / 清理复用。
  def self.class_owner_pairs(user_id, school: nil, active_users_only: false)
    scope = student_managers.where(user_id:)
    scope = scope.where(school_id: school.id) if school
    scope = scope.joins(:user).where(users: { archived_at: nil }) if active_users_only

    scope.flat_map do |user_campuse|
      Array(user_campuse.grade_ids).map(&:to_i)
        .product(Array(user_campuse.genre_ids).map(&:to_s))
        .map { |grade_id, genre| [ user_campuse.campuse_id, grade_id, genre ] }
    end.uniq
  end

  private
    # JSON 授权仍是业务事实来源；这里同步唯一槽位表，用数据库唯一索引兜住并发写入。
    def sync_grade_director_scopes
      grade_director_scopes.delete_all
      return unless student_manager?

      valid_grade_ids = Grade.where(campuse_id:).pluck(:id) & Array(grade_ids).map(&:to_i)
      rows = valid_grade_ids.product(Array(genre_ids)).map do |grade_id, genre|
        {
          user_campuse_id: id,
          campuse_id:,
          grade_id:,
          genre:,
          created_at: Time.current,
          updated_at: Time.current
        }
      end
      GradeDirectorScope.insert_all!(rows) if rows.any?
    rescue ActiveRecord::RecordNotUnique
      errors.add(:genre_ids, "年级与班型已被其他管理人占用")
      throw :abort
    end

    def grade_director_scope_changed?
      saved_change_to_role? || saved_change_to_grade_ids? || saved_change_to_genre_ids?
    end

    def grade_director_pairs_for(role_value, grade_id_values, genre_values)
      return [] unless role_value.to_s == "grade_director"

      Array(grade_id_values).map(&:to_i).product(Array(genre_values).map(&:to_s))
    end

    def log_grade_director_grant_added
      GradeDirectorAuditLog.record_grant_changes!(
        grant: self,
        added: grade_director_pairs_for(role, grade_ids, genre_ids),
        removed: [],
        actor: Current.user
      )
    end

    def log_grade_director_grant_changes
      before_role = saved_change_to_role ? saved_change_to_role.first : role
      before_grades = saved_change_to_grade_ids ? saved_change_to_grade_ids.first : grade_ids
      before_genres = saved_change_to_genre_ids ? saved_change_to_genre_ids.first : genre_ids

      before_pairs = grade_director_pairs_for(before_role, before_grades, before_genres)
      after_pairs = grade_director_pairs_for(role, grade_ids, genre_ids)

      GradeDirectorAuditLog.record_grant_changes!(
        grant: self,
        added: after_pairs - before_pairs,
        removed: before_pairs - after_pairs,
        actor: Current.user
      )
    end

    def log_grade_director_grant_removed
      GradeDirectorAuditLog.record_grant_changes!(
        grant: self,
        added: [],
        removed: grade_director_pairs_for(role, grade_ids, genre_ids),
        actor: Current.user
      )
    end

    def fill_school_from_campuse
      self.school_id = campuse.school_id if campuse
    end

    def clear_genre_ids_for_other_roles
      self.genre_ids = [] unless student_manager?
    end

    def grade_director_scope_present
      errors.add(:grade_ids, "年级主任至少选择一个年级") if Array(grade_ids).empty?
      errors.add(:genre_ids, "年级主任至少选择一个班型") if Array(genre_ids).empty?
    end

    def manager_genres_valid
      invalid = Array(genre_ids) - SemesterKlass::GENRE_MAP.values
      errors.add(:genre_ids, "包含无效班型") if invalid.any?
    end

    def manager_slot_available
      return if campuse_id.blank?

      mine = Array(grade_ids).map(&:to_i).product(Array(genre_ids))
      return if mine.empty?

      UserCampuse.student_managers.where(campuse_id:).where.not(id:).each do |other|
        next if other.marked_for_destruction?

        theirs = Array(other.grade_ids).map(&:to_i).product(Array(other.genre_ids))
        next if (mine & theirs).empty?

        errors.add(:genre_ids, "年级与班型已被其他管理人占用")
        break
      end
    end
end
