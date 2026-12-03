class CreateExamsAndScores < ActiveRecord::Migration[8.1]
  def change
    create_table :exams do |t|
      t.references :campuse, null: false, foreign_key: true
      t.references :semester, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.boolean :current, null: false, default: false
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }

      t.timestamps
    end
    add_index :exams, %i[campuse_id semester_id]
    add_index :exams, %i[campuse_id current]

    create_table :exam_records do |t|
      t.references :exam, null: false, foreign_key: { on_delete: :cascade }
      t.references :student, null: false, foreign_key: { on_delete: :cascade }
      t.references :grade, foreign_key: { on_delete: :nullify }
      t.integer :class_rank
      t.integer :grade_rank

      t.timestamps
    end
    add_index :exam_records, %i[exam_id student_id], unique: true

    create_table :exam_scores do |t|
      t.references :exam_record, null: false, foreign_key: { on_delete: :cascade }
      t.references :subject, null: false, foreign_key: { on_delete: :restrict }
      t.decimal :score, precision: 6, scale: 2
      t.decimal :full_score, precision: 6, scale: 2

      t.timestamps
    end
    add_index :exam_scores, %i[exam_record_id subject_id], unique: true

    add_column :campuses, :score_entry_pin, :string
  end
end
