class RemoveManualTransferOutFromAttendances < ActiveRecord::Migration[8.1]
  def change
    remove_column :attendances, :manual_transfer_out, :boolean, default: false, null: false
  end
end
