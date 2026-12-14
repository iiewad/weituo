class AddReserveRateThresholdToCampuses < ActiveRecord::Migration[8.1]
  def change
    add_column :campuses, :reserve_rate_threshold, :integer, default: 50, null: false
  end
end
