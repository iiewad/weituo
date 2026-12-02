class AddStatusBeforeTransferToAttendances < ActiveRecord::Migration[8.1]
  def change
    add_column :attendances, :status_before_transfer, :string
  end
end
