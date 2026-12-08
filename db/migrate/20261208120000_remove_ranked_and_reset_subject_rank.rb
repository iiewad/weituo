# 单科排名改为年级管理员手动录入的日校单科排名，不再由系统按成绩计算：
# 去掉收集配置里的「记排名」勾选，并清空旧的自动排名值（口径不同，不能当作日校排名继续展示）。
class RemoveRankedAndResetSubjectRank < ActiveRecord::Migration[8.1]
  def up
    remove_column :exam_full_scores, :ranked, :boolean, default: false, null: false
    ExamScore.reset_column_information
    ExamScore.update_all(subject_rank: nil)
  end

  def down
    add_column :exam_full_scores, :ranked, :boolean, default: false, null: false
  end
end
