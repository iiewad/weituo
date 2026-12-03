class CreateMakeupAttendances < ActiveRecord::Migration[8.1]
  def change
    create_table :makeup_attendances do |t|
      t.references :semester_klass, null: false, foreign_key: { on_delete: :cascade }
      t.references :course, null: false, foreign_key: { on_delete: :cascade }
      t.references :student, null: false, foreign_key: { on_delete: :cascade }
      t.references :source_semester_klass, null: false, foreign_key: { to_table: :semester_klasses, on_delete: :cascade }
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :makeup_attendances, %i[course_id student_id], unique: true
    add_index :makeup_attendances, %i[semester_klass_id student_id]
  end
end
