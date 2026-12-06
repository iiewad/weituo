class AddSubjectRanks < ActiveRecord::Migration[8.1]
  def change
    # 勾选的年级科目才计算并记录单科排名
    add_column :exam_full_scores, :ranked, :boolean, null: false, default: false
    add_column :exam_scores, :subject_rank, :integer
  end
end
