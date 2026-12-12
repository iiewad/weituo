class AddSourceSemesterKlassToSemesterKlasses < ActiveRecord::Migration[8.1]
  def change
    add_reference :semester_klasses, :source_semester_klass, null: true,
      foreign_key: { to_table: :semester_klasses, on_delete: :nullify }
  end
end
