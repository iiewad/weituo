class CreateSemesterAuditLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :semester_audit_logs do |t|
      t.references :campuse, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.string :event, null: false
      t.references :from_semester, foreign_key: { to_table: :semesters }
      t.references :to_semester, foreign_key: { to_table: :semesters }
      t.text :reason
      t.json :details

      t.timestamps
    end

    add_index :semester_audit_logs, [ :campuse_id, :created_at ]
  end
end
