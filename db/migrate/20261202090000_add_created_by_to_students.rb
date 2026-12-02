class AddCreatedByToStudents < ActiveRecord::Migration[8.1]
  def change
    add_reference :students, :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
  end
end
