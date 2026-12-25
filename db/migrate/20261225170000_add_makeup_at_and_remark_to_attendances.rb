class AddMakeupAtAndRemarkToAttendances < ActiveRecord::Migration[8.1]
  def change
    add_column :attendances, :makeup_at, :datetime
    add_column :attendances, :remark, :text
  end
end
