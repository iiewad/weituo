class TimeSlot < ApplicationRecord
  belongs_to :campuse

  LINE_PATTERN = /\A(\d{1,2})[:：](\d{2})\s*[-–—－~～至到，,]\s*(\d{1,2})[:：](\d{2})\z/

  validates :start_time, :end_time, presence: true
  validates :start_time, uniqueness: { scope: [ :campuse_id, :end_time ], message: "在当前校区已存在" }
  validate :end_time_after_start_time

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
    def end_time_after_start_time
      return if start_time.blank? || end_time.blank? || end_time > start_time

      errors.add(:end_time, "必须晚于开始时间")
    end
end
