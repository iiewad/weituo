class CreateExamFullScores < ActiveRecord::Migration[8.1]
  def change
    create_table :exam_full_scores do |t|
      t.references :exam, null: false, foreign_key: { on_delete: :cascade }
      t.references :grade, null: false, foreign_key: { on_delete: :cascade }
      t.references :subject, null: false, foreign_key: { on_delete: :cascade }
      t.decimal :full_score, precision: 6, scale: 2, null: false

      t.timestamps
    end
    add_index :exam_full_scores, %i[exam_id grade_id subject_id], unique: true
  end
end
