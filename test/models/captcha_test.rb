require "test_helper"

class CaptchaTest < ActiveSupport::TestCase
  test "generate_code returns four characters from the alphabet" do
    code = Captcha.generate_code

    assert_equal Captcha::LENGTH, code.length
    assert code.chars.all? { |char| Captcha::ALPHABET.include?(char) }
  end

  test "glyphs cover the full alphabet" do
    Captcha::ALPHABET.each_char do |char|
      rows = Captcha::GLYPHS[char]

      assert rows, "缺少字符 #{char} 的字形"
      assert_equal 7, rows.size
      assert rows.all? { |row| row.match?(/\A[.#]{5}\z/) }, "字符 #{char} 字形尺寸不对"
    end
  end

  test "render returns a png with the configured dimensions" do
    png = Captcha.render("AB3D")

    assert png.start_with?("\x89PNG\r\n\x1a\n".b)
    assert_equal [ Captcha::WIDTH, Captcha::HEIGHT ].pack("NN"), png.byteslice(16, 8)
  end

  test "verify accepts case-insensitive input and surrounding whitespace" do
    with_memory_cache do
      token = Captcha.store("AB3D")

      assert Captcha.verify(token, " ab3d ")
    end
  end

  test "verify accepts full-width input" do
    with_memory_cache do
      token = Captcha.store("AB3D")

      assert Captcha.verify(token, "ＡＢ３Ｄ")
    end
  end

  test "verify consumes the code even when input is wrong" do
    with_memory_cache do
      token = Captcha.store("AB3D")

      assert_not Captcha.verify(token, "XXXX")
      assert_not Captcha.verify(token, "AB3D")
    end
  end

  test "verify rejects missing tokens, blank input and expired codes" do
    with_memory_cache do
      assert_not Captcha.verify(nil, "AB3D")
      assert_not Captcha.verify("", "AB3D")
      assert_not Captcha.verify("not-a-real-token", "AB3D")

      token = Captcha.store("AB3D")
      assert_not Captcha.verify(token, "  ")

      token = Captcha.store("AB3D")
      travel Captcha::TTL + 1.second do
        assert_not Captcha.verify(token, "AB3D")
      end
    end
  end

  test "discard invalidates the stored code" do
    with_memory_cache do
      token = Captcha.store("AB3D")

      Captcha.discard(token)

      assert_not Captcha.verify(token, "AB3D")
    end
  end
end
