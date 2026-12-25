class NormalizeSalesIntentions < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      UPDATE communication_notes
      SET intention = CASE
        WHEN intention IN ('high', 'medium') THEN 'interested'
        WHEN intention = 'low' THEN 'not_interested'
        ELSE 'pending'
      END
      WHERE note_type = 'sales'
        AND (intention IN ('high', 'medium', 'low') OR intention IS NULL OR TRIM(intention) = '')
    SQL
  end

  def down
    execute <<~SQL.squish
      UPDATE communication_notes
      SET intention = CASE intention
        WHEN 'interested' THEN 'high'
        WHEN 'not_interested' THEN 'low'
      END
      WHERE intention IN ('interested', 'not_interested')
    SQL
  end
end
