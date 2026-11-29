class AddGenreIdsToUserCampuses < ActiveRecord::Migration[8.1]
  def change
    add_column :user_campuses, :genre_ids, :json
  end
end
