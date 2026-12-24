class CreateStudentMerges < ActiveRecord::Migration[8.1]
  def change
    create_table :student_merges do |t|
      t.references :campuse, null: false, foreign_key: true
      t.references :source_student, null: false, foreign_key: { to_table: :students }, index: { unique: true }
      t.references :target_student, null: false, foreign_key: { to_table: :students }
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.json :details

      t.timestamps
    end

    add_index :student_merges, [ :campuse_id, :created_at ]
  end
end
