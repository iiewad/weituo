class Subject < ApplicationRecord
  belongs_to :campuse

  validates :code, presence: true, uniqueness: { scope: :campuse_id }
  validates :name, presence: true, uniqueness: { scope: :campuse_id }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  has_many :teachers
  # 删除科目时预留率规则置空该维度（留空 = 通配），不删规则
  has_many :reserve_rate_rules, dependent: :nullify

  # 成绩录入、明细与导出统一按排序号排，同序号再按编码 / 名称
  scope :ordered, -> { order(:position, :code, :name) }

  def self.human_attribute_name(attribute, options = {})
    attribute == :position ? "排序号" : super
  end
end
