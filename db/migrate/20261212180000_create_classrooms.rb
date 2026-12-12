class CreateClassrooms < ActiveRecord::Migration[8.1]
  def change
    create_table :classrooms do |t|
      t.string :name, null: false
      t.integer :capacity
      t.string :remark
      t.bigint :campuse_id, null: false
      t.index :campuse_id
    end
    add_foreign_key :classrooms, :campuses
  end
end
