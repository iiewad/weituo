class Grade < ApplicationRecord
  belongs_to :campuse

  validates :level, presence: true, uniqueness: { scope: :campuse_id }
  validates :name, presence: true, uniqueness: { scope: :campuse_id }

  has_many :grade_subjects
  has_many :subjects, through: :grade_subjects
  has_many :semester_klasses
  # 删除年级时预留率规则置空该维度（留空 = 通配），不删规则
  has_many :reserve_rate_rules, dependent: :nullify
end
