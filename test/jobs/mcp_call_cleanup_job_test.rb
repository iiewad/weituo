require "test_helper"

class McpCallCleanupJobTest < ActiveJob::TestCase
  test "deletes calls older than the retention window" do
    old_call = McpCall.create!(tool: "get_context", status: "ok", created_at: 100.days.ago)
    fresh_call = McpCall.create!(tool: "get_context", status: "ok", created_at: 1.day.ago)

    McpCallCleanupJob.perform_now

    assert_not McpCall.exists?(old_call.id)
    assert McpCall.exists?(fresh_call.id)
  end
end
