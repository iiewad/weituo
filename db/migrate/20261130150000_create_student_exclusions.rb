class CreateStudentExclusions < ActiveRecord::Migration[8.1]
  def change
    create_table :student_exclusions do |t|
      t.references :campuse, null: false, foreign_key: true
      t.references :semester, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: { on_delete: :cascade }
      t.string :status, null: false, default: "pending"
      t.references :requested_by, null: false, foreign_key: { to_table: :users }
      t.references :reviewed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :reviewed_at
      t.text :review_note
      t.references :revoked_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :revoked_at
      t.text :revoke_note

      t.timestamps
    end

    add_index :student_exclusions, %i[campuse_id semester_id student_id status]
    add_index :student_exclusions, %i[semester_id status created_at]

    # 同一学员同一学期最多一条 pending/approved；不同学期可以分别排除。
    # MySQL 8 不允许在带外键的表上新增 STORED 生成列，这里使用 VIRTUAL。
    add_column :student_exclusions, :active_semester_id, :bigint,
      as: "CASE WHEN status IN ('pending','approved') THEN semester_id END", stored: false
    add_column :student_exclusions, :active_student_id, :bigint,
      as: "CASE WHEN status IN ('pending','approved') THEN student_id END", stored: false
    add_index :student_exclusions, %i[active_semester_id active_student_id], unique: true
  end
end
