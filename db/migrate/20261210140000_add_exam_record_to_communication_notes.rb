class AddExamRecordToCommunicationNotes < ActiveRecord::Migration[8.1]
  def change
    add_reference :communication_notes, :exam_record, null: true, foreign_key: { on_delete: :nullify }
  end
end
