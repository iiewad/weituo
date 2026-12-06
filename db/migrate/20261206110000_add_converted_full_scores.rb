class AddConvertedFullScores < ActiveRecord::Migration[8.1]
  def change
    # 第二个满分：按第一个满分录入后，自动折算成该满分制下的成绩
    add_column :exam_full_scores, :converted_full_score, :decimal, precision: 6, scale: 2
    add_column :exam_scores, :converted_score, :decimal, precision: 6, scale: 2
    add_column :exam_scores, :converted_full_score, :decimal, precision: 6, scale: 2
  end
end
