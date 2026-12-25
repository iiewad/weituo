class AddFeedbackToCommunicationNotes < ActiveRecord::Migration[8.1]
  def change
    add_column :communication_notes, :feedback, :text
  end
end
