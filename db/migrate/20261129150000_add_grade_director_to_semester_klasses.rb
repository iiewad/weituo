class AddGradeDirectorToSemesterKlasses < ActiveRecord::Migration[8.1]
  def change
    add_reference :semester_klasses, :grade_director, null: true,
      foreign_key: { to_table: :users, on_delete: :nullify }
  end
end
