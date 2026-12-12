class Classroom < ApplicationRecord
  belongs_to :campuse

  validates :name, presence: true,
    uniqueness: { scope: :campuse_id, message: "在当前校区已存在" }
  validates :capacity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
end
