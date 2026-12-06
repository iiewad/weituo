class ReplaceClassRankWithTotalScore < ActiveRecord::Migration[8.1]
  def change
    # 总分改为学员自己填（选填），不再由各科分数相加得出
    add_column :exam_records, :total_score, :decimal, precision: 6, scale: 2
    remove_column :exam_records, :class_rank, :integer
  end
end
