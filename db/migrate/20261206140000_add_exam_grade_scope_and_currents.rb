class AddExamGradeScopeAndCurrents < ActiveRecord::Migration[8.1]
  def up
    # 考试覆盖的年级：管理员新建默认全校年级，年级主任新建只覆盖自己的授权年级
    add_column :exams, :grade_ids, :json

    execute <<~SQL
      UPDATE exams e
      SET grade_ids = COALESCE(
        (SELECT JSON_ARRAYAGG(d.grade_id)
           FROM (SELECT DISTINCT f.grade_id FROM exam_full_scores f WHERE f.exam_id = e.id) d),
        (SELECT JSON_ARRAYAGG(g.id) FROM grades g WHERE g.campuse_id = e.campuse_id)
      )
    SQL

    # 每个年级各自一场当前考试（同一校区同一年级唯一）
    create_table :exam_grade_currents do |t|
      t.references :campuse, null: false, foreign_key: { on_delete: :cascade }
      t.references :grade, null: false, foreign_key: { on_delete: :cascade }
      t.references :exam, null: false, foreign_key: { on_delete: :cascade }

      t.timestamps
    end
    add_index :exam_grade_currents, %i[campuse_id grade_id], unique: true

    # 原来每校区唯一一场当前考试，迁移成它覆盖的每个年级各自当前
    execute <<~SQL
      INSERT INTO exam_grade_currents (campuse_id, grade_id, exam_id, created_at, updated_at)
      SELECT e.campuse_id, scope.grade_id, e.id, NOW(), NOW()
      FROM exams e
      JOIN JSON_TABLE(e.grade_ids, '$[*]' COLUMNS (grade_id BIGINT PATH '$')) AS scope
      WHERE e.current = 1
    SQL

    remove_column :exams, :current
  end

  def down
    add_column :exams, :current, :boolean, null: false, default: false
    execute <<~SQL
      UPDATE exams SET current = 1
      WHERE id IN (SELECT DISTINCT exam_id FROM exam_grade_currents)
    SQL
    drop_table :exam_grade_currents
    remove_column :exams, :grade_ids
  end
end
