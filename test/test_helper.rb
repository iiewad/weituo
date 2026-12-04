ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...

    # 学员批量导入只保留 Excel；测试里仍用 CSV 文本构造行数据，走同一套 import_rows。
    def import_students_text(campuse_id, text, **options)
      rows = text.to_s.split("\n").map { |line| Student.normalize_import_row(line.split(",", -1)) }
      Student.import_rows(campuse_id, rows, **options)
    end
  end
end
