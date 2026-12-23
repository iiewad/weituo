class ScopeStudentNameSeqByGrade < ActiveRecord::Migration[8.1]
  def up
    remove_index :students, column: [ :campuse_id, :name, :name_seq ]

    # 重名序号改为按年级分别从 1 编号，既有数据按同校区同年级同名建档顺序重排
    execute <<~SQL
      UPDATE students s
      JOIN (
        SELECT id, ROW_NUMBER() OVER (PARTITION BY campuse_id, grade_id, name ORDER BY id) AS seq
        FROM students
      ) ranked ON ranked.id = s.id
      SET s.name_seq = ranked.seq
    SQL

    add_index :students, [ :campuse_id, :grade_id, :name, :name_seq ], unique: true
  end

  def down
    remove_index :students, column: [ :campuse_id, :grade_id, :name, :name_seq ]

    execute <<~SQL
      UPDATE students s
      JOIN (
        SELECT id, ROW_NUMBER() OVER (PARTITION BY campuse_id, name ORDER BY id) AS seq
        FROM students
      ) ranked ON ranked.id = s.id
      SET s.name_seq = ranked.seq
    SQL

    add_index :students, [ :campuse_id, :name, :name_seq ], unique: true
  end
end
