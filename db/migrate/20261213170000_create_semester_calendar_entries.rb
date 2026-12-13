class CreateSemesterCalendarEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :semester_calendar_entries do |t|
      t.references :semester, null: false, foreign_key: true
      t.integer :seq, null: false
      t.string :day_type, null: false
      t.date :date, null: false
      t.string :note
      t.timestamps
    end
    add_index :semester_calendar_entries, [ :semester_id, :seq, :day_type ],
      unique: true, name: "idx_semester_calendar_entries_unique"
  end
end
