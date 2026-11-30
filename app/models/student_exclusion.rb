# 特殊学员排除：审批通过后，该学员在所属学期的统计报表中剔除（不计入分子/分母/名单）。
# 学员级、按学期生效；其他学期与预留表本身不受影响。
class StudentExclusion < ApplicationRecord
  STATUSES = {
    "pending" => "待审批",
    "approved" => "已通过",
    "rejected" => "已驳回",
    "revoked" => "已撤销"
  }.freeze
  ACTIVE_STATUSES = %w[pending approved].freeze

  belongs_to :campuse
  belongs_to :semester
  belongs_to :student
  belongs_to :requested_by, class_name: "User"
  belongs_to :reviewed_by, class_name: "User", optional: true
  belongs_to :revoked_by, class_name: "User", optional: true
  has_rich_text :reason

  validates :status, inclusion: { in: STATUSES.keys }
  validate :reason_body_present
  validate :student_belongs_to_campuse
  validate :semester_belongs_to_campuse
  validate :student_active_on_create, on: :create
  validate :single_active_record, if: :active_status?
  validate :review_fields_present, if: -> { approved? || rejected? }
  validate :rejection_note_present, if: :rejected?
  validate :revocation_fields_present, if: :revoked?

  scope :approved, -> { where(status: "approved") }
  scope :pending, -> { where(status: "pending") }
  scope :active, -> { where(status: ACTIVE_STATUSES) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # 统计报表用：一次取回本校区按学期分组的已通过学员 id
  def self.approved_student_ids_by_semester(campuse_id)
    approved.where(campuse_id:)
      .pluck(:semester_id, :student_id)
      .group_by(&:first)
      .transform_values { |pairs| pairs.map(&:last).to_set }
  end

  # 指定学期的已通过学员 id；semester_id 为空时返回本校区全部
  def self.approved_student_ids(campuse_id, semester_id = nil)
    scope = approved.where(campuse_id:)
    scope = scope.where(semester_id:) if semester_id
    scope.pluck(:student_id).to_set
  end

  def approve!(reviewer:, note: nil)
    transition!(from: "pending", to: "approved") do |record|
      record.reviewed_by = reviewer
      record.reviewed_at = Time.current
      record.review_note = note.presence
    end
  end

  def reject!(reviewer:, note:)
    if note.blank?
      errors.add(:review_note, "请填写驳回原因")
      return false
    end

    transition!(from: "pending", to: "rejected") do |record|
      record.reviewed_by = reviewer
      record.reviewed_at = Time.current
      record.review_note = note
    end
  end

  def revoke!(actor:, note: nil)
    transition!(from: "approved", to: "revoked") do |record|
      record.revoked_by = actor
      record.revoked_at = Time.current
      record.revoke_note = note.presence
    end
  end

  def pending?
    status == "pending"
  end

  def approved?
    status == "approved"
  end

  def rejected?
    status == "rejected"
  end

  def revoked?
    status == "revoked"
  end

  def status_label
    STATUSES.fetch(status, status)
  end

  private
    def active_status?
      ACTIVE_STATUSES.include?(status)
    end

    def reason_body_present
      return if reason&.to_plain_text&.strip.present?

      errors.add(:reason, "不能为空")
    end

    def transition!(from:, to:)
      with_lock do
        if status != from
          errors.add(:base, from == "approved" ? "只有已通过的排除可以撤销" : "该申请已处理")
          next false
        end

        self.status = to
        yield self
        save
      end
    end

    def student_belongs_to_campuse
      return if student.blank? || campuse.blank?
      return if student.campuse_id == campuse_id

      errors.add(:student, "不属于当前校区")
    end

    def student_active_on_create
      errors.add(:student, "已删除，不能发起排除申请") if student&.deleted_at.present?
    end

    def single_active_record
      return if student_id.blank? || semester_id.blank?

      scope = self.class.where(semester_id:, student_id:, status: ACTIVE_STATUSES)
      scope = scope.where.not(id: id) if persisted?
      errors.add(:student_id, "该学员本学期已有待审批或已通过的排除记录") if scope.exists?
    end

    def semester_belongs_to_campuse
      return if semester.blank? || campuse.blank?
      return if semester.campuse_id == campuse_id

      errors.add(:semester, "不属于当前校区")
    end

    def review_fields_present
      errors.add(:reviewed_by, "不能为空") if reviewed_by.blank?
      errors.add(:reviewed_at, "不能为空") if reviewed_at.blank?
    end

    def rejection_note_present
      errors.add(:review_note, "请填写驳回原因") if review_note.blank?
    end

    def revocation_fields_present
      errors.add(:revoked_by, "不能为空") if revoked_by.blank?
      errors.add(:revoked_at, "不能为空") if revoked_at.blank?
    end
end
