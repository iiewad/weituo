class AddClassroomToSemesterKlassesAndCourses < ActiveRecord::Migration[8.1]
  def change
    add_column :semester_klasses, :classroom_id, :bigint
    add_column :courses, :classroom_id, :bigint
    add_index :semester_klasses, :classroom_id
    add_index :courses, :classroom_id

    add_foreign_key :semester_klasses, :classrooms
    add_foreign_key :courses, :classrooms
  end
end
