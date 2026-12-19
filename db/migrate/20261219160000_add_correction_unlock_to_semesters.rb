class AddCorrectionUnlockToSemesters < ActiveRecord::Migration[8.1]
  def change
    add_column :semesters, :unlocked_at, :datetime
    add_column :semesters, :unlock_reason, :string
    add_reference :semesters, :unlock_actor, foreign_key: { to_table: :users }
  end
end
