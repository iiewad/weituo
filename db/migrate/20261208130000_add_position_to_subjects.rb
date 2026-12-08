# 科目排序号：平板录入、后台修正、成绩明细与导出的科目顺序统一按它排，
# 同序号时再按编码 / 名称排，保证老数据（默认 0）仍按编码稳定排序。
class AddPositionToSubjects < ActiveRecord::Migration[8.1]
  def change
    add_column :subjects, :position, :integer, null: false, default: 0
  end
end
