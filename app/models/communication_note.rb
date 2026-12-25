# 沟通台账（第一轮手动维护）：年级主任 / 管理员按学员登记沟通要点。
# 自动收录（企微会话存档）为后续阶段，表结构预留了扩展空间。
# 沟通分两类：home_school 家校沟通（学业预警口径）、sales 销售沟通（销售意向口径），数据与统计按类型隔离。
class CommunicationNote < ApplicationRecord
  CHANNELS = {
    "wechat" => "微信",
    "phone" => "电话",
    "meeting" => "面谈",
    "other" => "其他"
  }.freeze

  NOTE_TYPES = {
    "home_school" => "家校沟通",
    "sales" => "销售沟通"
  }.freeze
  DEFAULT_NOTE_TYPE = "home_school"

  # 家校沟通评价 0-5 档：留空表示本轮沟通仍在进行、可继续编辑；填写任一评分后锁定（仅超级管理员可再编辑 / 删除）。
  # 1 最需要关注，5 最轻；最近一次为 1 / 2 档时触发预警。
  SCORES = {
    0 => "不需要预警",
    1 => "整体问题大",
    2 => "久学不进步，退步",
    3 => "固定后进生",
    4 => "成绩波动大",
    5 => "持续关注"
  }.freeze

  # 销售沟通意向仅三档（未选择时按待定保存）；保存后锁定（规则同家校沟通评价），不触发学业预警。
  SALES_INTENTIONS = {
    "interested" => "有意向",
    "not_interested" => "无意向",
    "pending" => "待定"
  }.freeze
  DEFAULT_SALES_INTENTION = "pending"

  SECTION_LABELS = {
    "home_school" => {
      student_issue: "学生存在的问题",
      parent_feedback: "家长的反馈",
      school_plan: "学校处理方案"
    },
    "sales" => {
      student_issue: "学员情况",
      parent_feedback: "家长需求与顾虑",
      school_plan: "跟进计划",
      feedback: "意见反馈"
    }
  }.freeze

  SECTION_REQUIRED_MESSAGES = {
    "home_school" => "学生问题、家长反馈、学校处理方案至少填写一项",
    "sales" => "学员情况、家长需求与顾虑、跟进计划至少填写一项"
  }.freeze

  IN_PROGRESS_LABEL = "进行中"
  WARNING_SCORE_MAX = 2
  WARNING_LIST_SCORE_RANGE = 1..5
  DEFAULT_TIME_ZONE = "Asia/Shanghai"

  belongs_to :student
  belongs_to :campuse
  belongs_to :semester
  belongs_to :author, class_name: "User", optional: true
  belongs_to :guardian, optional: true
  belongs_to :exam_record, optional: true

  normalizes :intention, with: ->(value) { value.presence }
  normalizes :score, with: ->(value) { value.presence }

  before_validation :default_sales_intention, if: :sales?
  before_validation :clear_feedback_unless_not_interested

  validates :note_type, inclusion: { in: NOTE_TYPES.keys }
  validates :channel, inclusion: { in: CHANNELS.keys }
  validates :happened_at, presence: true
  # 评价可为空（本轮沟通进行中）；填写后须为 0-5 档。
  validates :score, inclusion: { in: SCORES.keys }, allow_nil: true
  validates :intention, inclusion: { in: SALES_INTENTIONS.keys }, allow_nil: true
  validate :evaluation_matches_note_type
  validate :at_least_one_section_present
  validate :feedback_required_for_not_interested
  validate :guardian_belongs_to_student
  validate :exam_record_belongs_to_student
  validate :happened_at_not_in_future

  scope :recent, -> { order(happened_at: :desc, id: :desc) }
  scope :warning, -> { home_school.where(score: 1..WARNING_SCORE_MAX) }
  scope :home_school, -> { where(note_type: "home_school") }
  scope :sales, -> { where(note_type: "sales") }

  # 登记表单默认带出北京时间；happened_at 仍按现有口径存储为无时区的墙上时间，
  # 因此取北京时区的年月日时分，再按 UTC 墙上时间返回，避免被数据库转成 UTC 后回显少 8 小时。
  def self.default_happened_at
    now = Time.current.in_time_zone(DEFAULT_TIME_ZONE)
    Time.utc(now.year, now.month, now.day, now.hour, now.min, now.sec)
  end

  def sales?
    note_type == "sales"
  end

  def home_school?
    note_type == DEFAULT_NOTE_TYPE
  end

  def note_type_label
    NOTE_TYPES.fetch(note_type, note_type)
  end

  def channel_label
    CHANNELS.fetch(channel, channel)
  end

  def score_label
    SCORES.fetch(score, IN_PROGRESS_LABEL)
  end

  def intention_label
    SALES_INTENTIONS.fetch(intention.presence || DEFAULT_SALES_INTENTION, IN_PROGRESS_LABEL)
  end

  def section_labels
    SECTION_LABELS.fetch(note_type, SECTION_LABELS.fetch(DEFAULT_NOTE_TYPE))
  end

  def warning?
    home_school? && score.to_i.between?(1, WARNING_SCORE_MAX)
  end

  def locked?
    sales? ? SALES_INTENTIONS.key?(intention) : SCORES.key?(score)
  end

  private
    def default_sales_intention
      self.intention = DEFAULT_SALES_INTENTION if intention.blank?
    end

    def clear_feedback_unless_not_interested
      self.feedback = nil unless sales? && intention == "not_interested"
    end

    def feedback_required_for_not_interested
      return unless sales? && intention == "not_interested"
      return if feedback.present?

      errors.add(:base, "选择无意向时，意见反馈不能为空")
    end

    def evaluation_matches_note_type
      if sales?
        errors.add(:score, "不适用于销售沟通") unless score.nil?
      else
        errors.add(:intention, "不适用于家校沟通") unless intention.nil?
      end
    end

    # 沟通信息有滞后性：学生问题 / 家长反馈 / 学校方案先记录已掌握的部分，后续可编辑补充。
    def at_least_one_section_present
      return if [ student_issue, parent_feedback, school_plan ].any?(&:present?)

      errors.add(:base, SECTION_REQUIRED_MESSAGES.fetch(note_type, SECTION_REQUIRED_MESSAGES.fetch(DEFAULT_NOTE_TYPE)))
    end

    def guardian_belongs_to_student
      return if guardian.blank? || student.blank?
      return if guardian.student_id == student_id

      errors.add(:guardian, "不属于该学员")
    end

    def exam_record_belongs_to_student
      return if exam_record.blank? || student.blank?
      return if exam_record.student_id == student_id

      errors.add(:exam_record, "不属于该学员")
    end

    def happened_at_not_in_future
      return if happened_at.blank? || happened_at <= 1.day.from_now

      errors.add(:happened_at, "不能晚于明天")
    end
end
