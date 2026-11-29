class CreateGradeDirectorSyncRuns < ActiveRecord::Migration[8.1]
  def change
    create_table :grade_director_sync_runs do |t|
      t.references :user, null: false, foreign_key: true
      t.string :job_type, null: false
      t.string :status, null: false, default: "pending"
      t.json :params
      t.text :error_message
      t.datetime :started_at
      t.datetime :finished_at

      t.timestamps
    end

    add_index :grade_director_sync_runs, [ :status, :created_at ]
  end
end
