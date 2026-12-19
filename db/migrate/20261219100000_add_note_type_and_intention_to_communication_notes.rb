class AddNoteTypeAndIntentionToCommunicationNotes < ActiveRecord::Migration[8.1]
  def change
    add_column :communication_notes, :note_type, :string, null: false, default: "home_school"
    add_column :communication_notes, :intention, :string
    add_index :communication_notes, [ :campuse_id, :note_type, :happened_at ],
      name: "index_communication_notes_on_campuse_type_happened_at"
  end
end
