class CreateTimeSlots < ActiveRecord::Migration[8.1]
  def change
    create_table :time_slots do |t|
      t.time :start_time, null: false
      t.time :end_time, null: false
      t.bigint :campuse_id, null: false
      t.index [ :campuse_id, :start_time, :end_time ], unique: true
    end
    add_foreign_key :time_slots, :campuses
  end
end
