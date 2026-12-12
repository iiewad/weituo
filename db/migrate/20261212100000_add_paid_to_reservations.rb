# 预留表的缴费标记：记录该预留学员是否已经缴费，默认未缴。
class AddPaidToReservations < ActiveRecord::Migration[8.1]
  def change
    add_column :reservations, :paid, :boolean, null: false, default: false
  end
end
