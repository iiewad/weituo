class DropStudentIntentions < ActiveRecord::Migration[8.1]
  def up
    drop_table :student_intentions
  end

  def down
    create_table :student_intentions do |t|
      t.references :student, null: false, foreign_key: true
      t.references :campuse, null: false, foreign_key: true
      t.references :source_semester, null: false, foreign_key: { to_table: :semesters }
      t.references :target_semester, null: false, foreign_key: { to_table: :semesters }
      t.references :subject, null: false, foreign_key: true
      t.string :intention, null: false, default: "pending"
      t.string :note
      t.references :updated_by, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :student_intentions, [ :student_id, :target_semester_id, :subject_id ],
      unique: true, name: "index_student_intentions_on_student_target_subject"
  end
end
