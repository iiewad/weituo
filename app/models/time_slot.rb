class TimeSlot < ApplicationRecord
  belongs_to :campuse
  has_many :semester_klasses, inverse_of: :time_slot
  has_many :courses, inverse_of: :time_slot

  LINE_PATTERN = /\A(\d{1,2})[:：](\d{2})\s*[-–—－~～至到，,]\s*(\d{1,2})[:：](\d{2})\z/

  validates :start_time, :end_time, presence: true
  validates :start_time, uniqueness: { scope: [ :campuse_id, :end_time ], message: "在当前校区已存在" }
  validate :end_time_after_start_time

  # 时段被班级默认时段或课次单独设置引用时不允许删除
  before_destroy :prevent_when_in_use

  def label
    "#{start_time.strftime("%H:%M")}-#{end_time.strftime("%H:%M")}"
  end

  # 按「补课日期 + 校区配置的上课时段」拼出补课日期时间；缺项、日期无效或时段不属于该校区时返回 nil
  def self.makeup_at(date_input, time_slot_id, campuse_id:)
    date = parse_date(date_input)
    slot = where(campuse_id: campuse_id).find_by(id: time_slot_id) if time_slot_id.present?
    return nil unless date && slot

    Time.zone.local(date.year, date.month, date.day, slot.start_time.hour, slot.start_time.min)
  end

  def self.parse_date(value)
    return nil if value.blank?

    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end
  private_class_method :parse_date

  # 按行导入时段文本（如「7:30-10:00」），返回 [新增数, 跳过数]
  def self.add_by_text(campuse_id, str)
    created = 0
    skipped = 0

    str.to_s.split("\n").each do |line|
      line = line.strip
      next if line.blank?

      match = line.match(LINE_PATTERN)
      unless match
        skipped += 1
        next
      end

      start_hour, start_minute, end_hour, end_minute = match.captures.map(&:to_i)
      unless start_hour.between?(0, 23) && start_minute.between?(0, 59) &&
          end_hour.between?(0, 23) && end_minute.between?(0, 59)
        skipped += 1
        next
      end

      time_slot = new(
        campuse_id: campuse_id,
        start_time: format("%02d:%02d", start_hour, start_minute),
        end_time: format("%02d:%02d", end_hour, end_minute)
      )
      if time_slot.save
        created += 1
      else
        skipped += 1
      end
    end

    [ created, skipped ]
  end

  private
    def prevent_when_in_use
      return unless semester_klasses.exists? || courses.exists?

      errors.add(:base, "该时段已被班级或课次使用，请先更换时段")
      throw :abort
    end

    def end_time_after_start_time
      return if start_time.blank? || end_time.blank? || end_time > start_time

      errors.add(:end_time, "必须晚于开始时间")
    end
end
