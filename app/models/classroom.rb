class Classroom < ApplicationRecord
  belongs_to :campuse
  has_many :semester_klasses, inverse_of: :classroom
  has_many :courses, inverse_of: :classroom

  IMPORT_HEADERS = [ "教室", "教室名称", "名称", "name" ].freeze

  validates :name, presence: true,
    uniqueness: { scope: :campuse_id, message: "在当前校区已存在" }
  validates :capacity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true

  # 教室被班级默认教室或课次单独设置引用时不允许删除，避免课表丢失教室信息
  before_destroy :prevent_when_in_use

  # 按行导入教室（如「A101」或「A102,30」），返回 [新增数, 跳过数]
  def self.add_by_text(campuse_id, str)
    created = 0
    skipped = 0

    str.to_s.split("\n").each do |line|
      name, capacity = line.strip.split(/[,\t，]/).map(&:strip)
      next if name.blank? || IMPORT_HEADERS.include?(name)

      capacity = capacity.presence
      if capacity && capacity !~ /\A\d+\z/
        skipped += 1
        next
      end

      classroom = new(name: name, capacity: capacity&.to_i, campuse_id: campuse_id)
      if classroom.save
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

      errors.add(:base, "该教室已被班级或课次使用，请先更换教室")
      throw :abort
    end
end
