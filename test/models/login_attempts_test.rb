require "test_helper"

class LoginAttemptsTest < ActiveSupport::TestCase
  test "requires captcha after three failures from the same ip" do
    with_memory_cache do
      assert_not LoginAttempts.require_captcha?(ip: "1.2.3.4")

      3.times { LoginAttempts.record_failure(ip: "1.2.3.4") }

      assert LoginAttempts.require_captcha?(ip: "1.2.3.4")
      assert_not LoginAttempts.require_captcha?(ip: "5.6.7.8")
    end
  end

  test "requires captcha for a username across ips" do
    with_memory_cache do
      %w[1.1.1.1 2.2.2.2 3.3.3.3].each { |ip| LoginAttempts.record_failure(ip: ip, name: "user1") }

      assert LoginAttempts.require_captcha?(ip: "4.4.4.4", name: "user1")
      assert_not LoginAttempts.require_captcha?(ip: "4.4.4.4", name: "user2")
    end
  end

  test "normalizes usernames like the database collation" do
    with_memory_cache do
      LoginAttempts.record_failure(ip: "1.1.1.1", name: "user1")
      LoginAttempts.record_failure(ip: "2.2.2.2", name: " USER1 ")
      LoginAttempts.record_failure(ip: "3.3.3.3", name: "ｕｓｅｒ１")

      assert LoginAttempts.require_captcha?(ip: "9.9.9.9", name: "user1")
    end

    with_memory_cache do
      LoginAttempts.record_failure(ip: "1.1.1.1", name: "josé")
      LoginAttempts.record_failure(ip: "2.2.2.2", name: "jose")
      LoginAttempts.record_failure(ip: "3.3.3.3", name: "JOSÉ")

      assert LoginAttempts.require_captcha?(ip: "9.9.9.9", name: "jose")
    end
  end

  test "clear resets both ip and username counters" do
    with_memory_cache do
      3.times { LoginAttempts.record_failure(ip: "1.2.3.4", name: "user1") }
      assert LoginAttempts.require_captcha?(ip: "1.2.3.4", name: "user1")

      LoginAttempts.clear(ip: "1.2.3.4", name: "USER1")

      assert_not LoginAttempts.require_captcha?(ip: "1.2.3.4", name: "user1")
      assert_equal 0, LoginAttempts.failure_count(ip: "1.2.3.4", name: "user1")
    end
  end

  test "failures expire after the window" do
    with_memory_cache do
      3.times { LoginAttempts.record_failure(ip: "1.2.3.4", name: "user1") }
      assert LoginAttempts.require_captcha?(ip: "1.2.3.4")

      travel LoginAttempts::WINDOW + 1.second do
        assert_not LoginAttempts.require_captcha?(ip: "1.2.3.4")
        assert_not LoginAttempts.require_captcha?(ip: "9.9.9.9", name: "user1")
      end
    end
  end

  test "is safe with the null cache store" do
    LoginAttempts.record_failure(ip: "1.2.3.4", name: "user1")

    assert_not LoginAttempts.require_captcha?(ip: "1.2.3.4", name: "user1")
    assert_equal 0, LoginAttempts.failure_count(ip: "1.2.3.4", name: "user1")

    LoginAttempts.clear(ip: "1.2.3.4", name: "user1")
  end
end
