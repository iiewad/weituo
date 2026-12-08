# 沟通台账（第一轮手动维护）：年级主任 / 管理员按学员登记家校沟通要点。
# 自动收录（企微会话存档）为后续阶段，表结构预留了扩展空间。
class CommunicationNote < ApplicationRecord
  CHANNELS = {
    "wechat" => "微信",
    "phone" => "电话",
    "meeting" => "面谈",
    "other" => "其他"
  }.freeze

  belongs_to :student
  belongs_to :campuse
  belongs_to :semester
  belongs_to :author, class_name: "User", optional: true
  belongs_to :guardian, optional: true

  validates :channel, inclusion: { in: CHANNELS.keys }
  validates :summary, presence: true
  validates :happened_at, presence: true
  validate :guardian_belongs_to_student
  validate :happened_at_not_in_future

  scope :recent, -> { order(happened_at: :desc, id: :desc) }

  def channel_label
    CHANNELS.fetch(channel, channel)
  end

  private
    def guardian_belongs_to_student
      return if guardian.blank? || student.blank?
      return if guardian.student_id == student_id

      errors.add(:guardian, "不属于该学员")
    end

    def happened_at_not_in_future
      return if happened_at.blank? || happened_at <= 1.day.from_now

      errors.add(:happened_at, "不能晚于明天")
    end
end
