# 年级主任授权与班级归属的变更审计。
# 每行只描述一个最小变更：某主任新增/移除一个「校区 + 年级 + 班型」授权，
# 或某班级被归到/解除某个主任。actor 记录触发人（系统任务为空）。
class GradeDirectorAuditLog < ApplicationRecord
  EVENTS = {
    "grant_added" => "新增授权",
    "grant_removed" => "移除授权",
    "class_assigned" => "班级归属",
    "class_released" => "解除归属"
  }.freeze

  belongs_to :actor, class_name: "User", optional: true
  belongs_to :user, class_name: "User"
  belongs_to :campuse
  belongs_to :semester_klass, optional: true

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def event_label
    EVENTS.fetch(event, event)
  end

  # added / removed 为 [[grade_id, genre], ...]
  def self.record_grant_changes!(grant:, added:, removed:, actor: nil)
    now = Time.current
    rows = []
    added.each do |grade_id, genre|
      rows << grant_row(grant:, event: "grant_added", grade_id:, genre:, actor:, now:)
    end
    removed.each do |grade_id, genre|
      rows << grant_row(grant:, event: "grant_removed", grade_id:, genre:, actor:, now:)
    end
    insert_all(rows) if rows.any?
  end

  def self.record_classes!(event:, user:, klass_ids:, actor: nil, details: nil)
    ids = Array(klass_ids).compact.uniq
    return if ids.empty?

    now = Time.current
    rows = SemesterKlass.where(id: ids).pluck(:id, :campuse_id, :grade_id, :genre).map do |klass_id, campuse_id, grade_id, genre|
      {
        event:,
        actor_id: actor&.id,
        user_id: user.id,
        campuse_id:,
        grade_id:,
        genre:,
        semester_klass_id: klass_id,
        details:,
        created_at: now,
        updated_at: now
      }
    end
    insert_all(rows) if rows.any?
  end

  def self.grant_row(grant:, event:, grade_id:, genre:, actor:, now:)
    {
      event:,
      actor_id: actor&.id,
      user_id: grant.user_id,
      campuse_id: grant.campuse_id,
      grade_id:,
      genre:,
      semester_klass_id: nil,
      details: nil,
      created_at: now,
      updated_at: now
    }
  end
  private_class_method :grant_row
end
