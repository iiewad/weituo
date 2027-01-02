class AddExamTypeToExams < ActiveRecord::Migration[8.1]
  def up
    add_column :exams, :exam_type, :string, null: false, default: "weekly"
    # 名称是现存数据里区分考试类型的唯一线索，按关键词回填，其余归入「其它」
    execute <<~SQL.squish
      UPDATE exams SET exam_type = CASE
        WHEN name LIKE '%周测%' THEN 'weekly'
        WHEN name LIKE '%月考%' THEN 'monthly'
        WHEN name LIKE '%期中%' THEN 'midterm'
        WHEN name LIKE '%期末%' THEN 'final'
        ELSE 'other'
      END
    SQL
  end

  def down
    remove_column :exams, :exam_type
  end
end
