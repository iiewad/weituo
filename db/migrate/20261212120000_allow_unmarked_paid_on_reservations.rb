# 预留缴费改为三态：NULL = 已预留但未标记缴费，false = 未缴费，true = 已缴费。
class AllowUnmarkedPaidOnReservations < ActiveRecord::Migration[8.1]
  def change
    change_column_default :reservations, :paid, from: false, to: nil
    change_column_null :reservations, :paid, true
  end
end
