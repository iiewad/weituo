class KlassStudent < ApplicationRecord
  include AASM

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  belongs_to :semester_klass
  belongs_to :student
  # 转入来源班与入班课次：仅转出转入时写入，供转入班展示「由 X 转入 · 第 N 课起」
  belongs_to :transfer_source_klass, class_name: "SemesterKlass", optional: true
  has_many :attendances, dependent: :destroy

  enum :status, [ :out, :in, :transfer ]

  aasm column: :status, enum: true do
    state :in, initial: true
    state :out
    state :transfer

    event :mark_out do
      transitions from: [ :in, :transfer ], to: :out
    end

    event :mark_transfer do
      transitions from: [ :in, :out ], to: :transfer
    end
  end

  def archive!
    update!(archived_at: Time.current)
  end

  def restore!
    update!(archived_at: nil, status: :in)
  end

  # 撤销退课：恢复最近一段连续退课的考勤，并把报名状态改回在班。
  # 这是学员回班的唯一入口（考勤卡不再提供「重新加入」）；转出不可撤销，需在转入班反向转出。
  # 只处理 quit 行，保留 transfer 历史与更早的缺课记录。
  def reinstate!
    transaction do
      ordered = attendances.joins(:course).order("courses.seq").to_a
      last_present = ordered.rindex { |row| !row.status.in?(%w[quit transfer]) }
      streak = ordered[(last_present ? last_present + 1 : 0)..] || []

      streak.each do |row|
        next unless row.status == "quit"

        row.update!(status: "normal")
      end

      # reload 后写入，避免关联实例过期导致脏检查跳过更新
      reload.update!(status: :in)
    end
  end
end
