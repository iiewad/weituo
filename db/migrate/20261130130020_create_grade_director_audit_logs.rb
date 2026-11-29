class CreateGradeDirectorAuditLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :grade_director_audit_logs do |t|
      t.string :event, null: false
      t.references :actor, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :user, null: false, foreign_key: { to_table: :users, on_delete: :cascade }
      t.references :campuse, null: false, foreign_key: true
      t.bigint :grade_id
      t.string :genre
      t.references :semester_klass, null: true, foreign_key: { on_delete: :nullify }
      t.json :details

      t.timestamps
    end

    add_index :grade_director_audit_logs, [ :event, :created_at ]
    add_index :grade_director_audit_logs, [ :user_id, :created_at ]
  end
end
