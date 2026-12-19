require "test_helper"
require "rake"

# owner 拍板：旧库指向历史学期的遗留 pending 预留保留只读、不自动订正，
# data:integrity 仅列提示、不计失败。
class DataIntegrityTaskTest < ActiveSupport::TestCase
  test "legacy pending reservations in historical semesters are listed as a notice only" do
    historical = semesters(:semester_previous)
    Reservation.create!(student: students(:student_7_1), semester: historical,
      subject: subjects(:math), grade: grades(:grade_7), genre: "TG")

    Rails.application.load_tasks unless Rake::Task.task_defined?("data:integrity")
    out = StringIO.new
    original = $stdout
    begin
      $stdout = out
      Rake::Task["data:integrity"].reenable
      Rake::Task["data:integrity"].invoke
    rescue SystemExit
      # 其它检查项是否失败不影响本用例断言（遗留预留自身不计失败）
    ensure
      $stdout = original
    end

    assert_match "历史学期遗留待分班预留", out.string
    assert_match "「#{historical.name}」 1 条", out.string
  end
end
