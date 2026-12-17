class DropReserveRateRules < ActiveRecord::Migration[8.1]
  def up
    drop_table :reserve_rate_rules
  end

  def down
    create_table :reserve_rate_rules do |t|
      t.references :campuse, null: false, foreign_key: true
      t.references :semester, null: false, foreign_key: true
      t.references :grade, foreign_key: true
      t.references :subject, foreign_key: true
      t.string :genre
      t.integer :threshold, null: false
      t.timestamps
    end
    add_index :reserve_rate_rules, [ :campuse_id, :semester_id ],
      name: "idx_reserve_rate_rules_scope"
  end
end
