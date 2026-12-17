class RemoveReserveRateThresholdFromCampuses < ActiveRecord::Migration[8.1]
  def up
    remove_column :campuses, :reserve_rate_threshold
  end

  def down
    add_column :campuses, :reserve_rate_threshold, :integer, default: 50, null: false
  end
end
