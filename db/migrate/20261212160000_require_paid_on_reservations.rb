class RequirePaidOnReservations < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE reservations SET paid = FALSE WHERE paid IS NULL"
    change_column_default :reservations, :paid, from: nil, to: false
    change_column_null :reservations, :paid, false
  end

  def down
    change_column_null :reservations, :paid, true
    change_column_default :reservations, :paid, from: false, to: nil
  end
end
