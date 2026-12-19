class AddUniqueCurrentSemesterIndex < ActiveRecord::Migration[8.1]
  def up
    # 先修复可能存在的脏数据：有学期但无 current 的校区，由序号最小的学期接替
    execute <<~SQL
      UPDATE semesters se
      JOIN (
        SELECT s.campuse_id, MIN(s.seq) AS min_seq
        FROM semesters s
        GROUP BY s.campuse_id
        HAVING SUM(CASE WHEN s.current = 1 THEN 1 ELSE 0 END) = 0
      ) missing ON missing.campuse_id = se.campuse_id AND missing.min_seq = se.seq
      SET se.current = 1
    SQL

    # 同一校区存在多条 current 时，保留其中序号最小的一条
    execute <<~SQL
      UPDATE semesters se
      JOIN (
        SELECT s.campuse_id, MIN(s.seq) AS keep_seq
        FROM semesters s
        WHERE s.current = 1
        GROUP BY s.campuse_id
        HAVING COUNT(*) > 1
      ) duplicate ON duplicate.campuse_id = se.campuse_id
      SET se.current = 0
      WHERE se.current = 1 AND se.seq <> duplicate.keep_seq
    SQL

    # MySQL 无部分唯一索引：用生成列把「非 current 行」置 NULL，唯一索引只约束 current 行
    execute <<~SQL
      ALTER TABLE semesters
      ADD COLUMN current_campuse_id BIGINT GENERATED ALWAYS AS (IF(current = 1, campuse_id, NULL)) STORED
    SQL
    add_index :semesters, :current_campuse_id, unique: true, name: "index_semesters_one_current_per_campuse"
  end

  def down
    remove_index :semesters, name: "index_semesters_one_current_per_campuse"
    remove_column :semesters, :current_campuse_id
  end
end
