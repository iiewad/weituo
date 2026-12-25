require "digest"
require "securerandom"
require "zlib"

# 登录图形验证码：纯 Ruby 画 5x7 点阵字符并编码为 PNG，不依赖 libvips（ActiveStorage 会拦截不可信 SVG）。
# 正确的验证码只以 SHA256 摘要存进 Rails.cache，session 里只带随机 token，校验一次即作废。
class Captcha
  LENGTH = 4
  TTL = 5.minutes
  WIDTH = 132
  HEIGHT = 44
  ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
  CACHE_PREFIX = "captcha/"

  GLYPHS = {
    "A" => [ ".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#" ],
    "B" => [ "####.", "#...#", "#...#", "####.", "#...#", "#...#", "####." ],
    "C" => [ ".###.", "#...#", "#....", "#....", "#....", "#...#", ".###." ],
    "D" => [ "####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####." ],
    "E" => [ "#####", "#....", "#....", "####.", "#....", "#....", "#####" ],
    "F" => [ "#####", "#....", "#....", "####.", "#....", "#....", "#...." ],
    "G" => [ ".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".###." ],
    "H" => [ "#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#" ],
    "J" => [ "..###", "....#", "....#", "....#", "#...#", "#...#", ".###." ],
    "K" => [ "#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#" ],
    "M" => [ "#...#", "##.##", "#.#.#", "#...#", "#...#", "#...#", "#...#" ],
    "N" => [ "#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#" ],
    "P" => [ "####.", "#...#", "#...#", "####.", "#....", "#....", "#...." ],
    "Q" => [ ".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#" ],
    "R" => [ "####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#" ],
    "S" => [ ".####", "#....", "#....", ".###.", "....#", "....#", "####." ],
    "T" => [ "#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.." ],
    "U" => [ "#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###." ],
    "V" => [ "#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.." ],
    "W" => [ "#...#", "#...#", "#...#", "#...#", "#.#.#", "##.##", "#...#" ],
    "X" => [ "#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#" ],
    "Y" => [ "#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.." ],
    "Z" => [ "#####", "....#", "...#.", "..#..", ".#...", "#....", "#####" ],
    "2" => [ ".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####" ],
    "3" => [ "####.", "....#", "....#", ".###.", "....#", "....#", "####." ],
    "4" => [ "...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#." ],
    "5" => [ "#####", "#....", "####.", "....#", "....#", "#...#", ".###." ],
    "6" => [ ".###.", "#....", "#....", "####.", "#...#", "#...#", ".###." ],
    "7" => [ "#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..." ],
    "8" => [ ".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###." ],
    "9" => [ ".###.", "#...#", "#...#", ".####", "....#", "....#", ".###." ]
  }.freeze

  class << self
    def generate_code
      Array.new(LENGTH) { ALPHABET[SecureRandom.random_number(ALPHABET.size)] }.join
    end

    def render(code)
      rows = Array.new(HEIGHT) { Array.new(WIDTH) { background_color } }
      draw_noise_lines(rows, count: 2, alpha: 0.55)
      draw_glyphs(rows, normalize(code))
      draw_noise_lines(rows, count: 2, alpha: 0.35)
      draw_speckles(rows, count: 36)
      encode_png(rows)
    end

    def store(code)
      token = SecureRandom.urlsafe_base64(24)
      Rails.cache.write(cache_key(token), digest(code), expires_in: TTL)
      token
    end

    def verify(token, input)
      return false if token.blank?

      key = cache_key(token)
      stored = Rails.cache.read(key)
      Rails.cache.delete(key)
      return false if stored.blank?

      given = normalize(input)
      return false if given.empty?

      ActiveSupport::SecurityUtils.secure_compare(stored, digest(given))
    end

    def discard(token)
      Rails.cache.delete(cache_key(token)) if token.present?
    end

    private
      def normalize(value)
        value.to_s.unicode_normalize(:nfkc).strip.upcase
      end

      def digest(code)
        Digest::SHA256.hexdigest(normalize(code))
      end

      def cache_key(token)
        "#{CACHE_PREFIX}#{token}"
      end

      def background_color
        [ 244 + rand(8), 246 + rand(7), 248 + rand(7) ]
      end

      def draw_glyphs(rows, code)
        code.each_char.with_index do |char, index|
          glyph = GLYPHS.fetch(char)
          scale = 4
          angle = rand(-16..16) * Math::PI / 180
          cos = Math.cos(angle)
          sin = Math.sin(angle)
          center_x = 18 + index * 32 + rand(-2..2)
          center_y = HEIGHT / 2 + rand(-4..4)
          color = [ rand(20..110), rand(20..110), rand(20..130) ]

          fill_glyph(rows, glyph, scale, center_x, center_y, cos, sin, color)
        end
      end

      def fill_glyph(rows, glyph, scale, center_x, center_y, cos, sin, color)
        half_width = glyph.first.size * scale / 2.0
        half_height = glyph.size * scale / 2.0
        radius = Math.hypot(half_width, half_height).ceil
        min_x = [ (center_x - radius), 0 ].max
        max_x = [ (center_x + radius), WIDTH - 1 ].min
        min_y = [ (center_y - radius), 0 ].max
        max_y = [ (center_y + radius), HEIGHT - 1 ].min

        (min_y..max_y).each do |y|
          (min_x..max_x).each do |x|
            dx = x + 0.5 - center_x
            dy = y + 0.5 - center_y
            local_x = dx * cos + dy * sin + half_width
            local_y = -dx * sin + dy * cos + half_height
            col = (local_x / scale).floor
            row = (local_y / scale).floor
            next unless col >= 0 && col < glyph.first.size && row >= 0 && row < glyph.size

            rows[y][x] = color.dup if glyph[row][col] == "#"
          end
        end
      end

      def draw_noise_lines(rows, count:, alpha:)
        count.times do
          x1 = rand(0..20)
          y1 = rand(6..(HEIGHT - 6))
          x2 = rand((WIDTH - 20)..WIDTH)
          y2 = rand(6..(HEIGHT - 6))
          color = [ rand(120..210), rand(120..210), rand(150..225) ]

          each_line_pixel(x1, y1, x2, y2) do |x, y|
            next unless x.between?(0, WIDTH - 1) && y.between?(0, HEIGHT - 1)

            blend(rows[y][x], color, alpha)
          end
        end
      end

      def each_line_pixel(x1, y1, x2, y2)
        dx = (x2 - x1).abs
        dy = -(y2 - y1).abs
        step_x = x1 < x2 ? 1 : -1
        step_y = y1 < y2 ? 1 : -1
        error = dx + dy
        x = x1
        y = y1

        loop do
          yield x, y
          break if x == x2 && y == y2

          doubled = 2 * error
          if doubled >= dy
            error += dy
            x += step_x
          end
          if doubled <= dx
            error += dx
            y += step_y
          end
        end
      end

      def draw_speckles(rows, count:)
        count.times do
          x = rand(WIDTH)
          y = rand(HEIGHT)
          shade = rand(150..210)
          blend(rows[y][x], [ shade, shade + rand(10), shade + rand(20) ], 0.35)
        end
      end

      def blend(pixel, color, alpha)
        3.times do |channel|
          pixel[channel] = (pixel[channel] * (1 - alpha) + color[channel] * alpha).round.clamp(0, 255)
        end
      end

      def encode_png(rows)
        raw = "".b
        rows.each do |row|
          raw << "\x00".b
          row.each { |pixel| raw << pixel.pack("C3") }
        end

        ihdr = [ WIDTH, HEIGHT, 8, 2, 0, 0, 0 ].pack("NNCCCCC")
        png = "\x89PNG\r\n\x1a\n".b
        png << png_chunk("IHDR", ihdr)
        png << png_chunk("IDAT", Zlib::Deflate.deflate(raw))
        png << png_chunk("IEND", "".b)
        png
      end

      def png_chunk(type, data)
        type = type.b
        data = data.b
        [ data.bytesize ].pack("N") + type + data + [ Zlib.crc32(type + data) ].pack("N")
      end
  end
end
