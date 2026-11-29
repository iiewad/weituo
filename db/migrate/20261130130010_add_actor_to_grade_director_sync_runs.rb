class AddActorToGradeDirectorSyncRuns < ActiveRecord::Migration[8.1]
  def change
    add_reference :grade_director_sync_runs, :actor, null: true,
      foreign_key: { to_table: :users, on_delete: :nullify }
  end
end
