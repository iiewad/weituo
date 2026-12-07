class AddEntryDateToTeachers < ActiveRecord::Migration[8.1]
  def change
    add_column :teachers, :entry_date, :date
  end
end
