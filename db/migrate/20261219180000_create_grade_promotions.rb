class CreateGradePromotions < ActiveRecord::Migration[8.1]
  def change
    create_table :grade_promotions do |t|
      t.references :campuse, null: false, foreign_key: true
      t.date :academic_year, null: false
      t.references :actor, foreign_key: { to_table: :users }
      t.references :target_semester, foreign_key: { to_table: :semesters }
      t.datetime :executed_at
      t.integer :promoted_count, default: 0, null: false
      t.integer :held_count, default: 0, null: false
      t.integer :unchanged_count, default: 0, null: false
      t.integer :affected_reservations, default: 0, null: false
      t.json :details

      t.timestamps
    end

    add_index :grade_promotions, [ :campuse_id, :academic_year ], unique: true
  end
end
