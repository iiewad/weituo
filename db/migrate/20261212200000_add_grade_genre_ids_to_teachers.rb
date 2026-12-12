class AddGradeGenreIdsToTeachers < ActiveRecord::Migration[8.1]
  def change
    add_column :teachers, :grade_ids, :json
    add_column :teachers, :genre_ids, :json
  end
end
