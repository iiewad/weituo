class CreateCommunicationNotes < ActiveRecord::Migration[8.1]
  def change
    create_table :communication_notes do |t|
      t.references :student, null: false, foreign_key: true
      t.references :campuse, null: false, foreign_key: true
      t.references :semester, null: false, foreign_key: true
      t.references :author, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :guardian, foreign_key: true
      t.datetime :happened_at, null: false
      t.string :channel, null: false
      t.text :summary, null: false

      t.timestamps
    end

    add_index :communication_notes, [ :campuse_id, :happened_at ]
    add_index :communication_notes, [ :student_id, :happened_at ]
  end
end
