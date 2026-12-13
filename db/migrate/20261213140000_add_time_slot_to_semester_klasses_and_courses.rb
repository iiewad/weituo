class AddTimeSlotToSemesterKlassesAndCourses < ActiveRecord::Migration[8.1]
  def change
    add_column :semester_klasses, :time_slot_id, :bigint
    add_column :courses, :time_slot_id, :bigint
    add_index :semester_klasses, :time_slot_id
    add_index :courses, :time_slot_id

    add_foreign_key :semester_klasses, :time_slots
    add_foreign_key :courses, :time_slots
  end
end
