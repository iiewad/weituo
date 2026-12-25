class AddMakeupAtAndRemarkToMakeupAttendances < ActiveRecord::Migration[8.1]
  def change
    add_column :makeup_attendances, :makeup_at, :datetime
    add_column :makeup_attendances, :remark, :text
  end
end
