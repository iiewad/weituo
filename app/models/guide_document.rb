# 按当前账号角色过滤操作指南：文档里用 <!-- guide:roles=... --> 标注章节，
# 只渲染当前角色可见的部分；未标注的章节默认所有角色可见。
class GuideDocument
  ROLE_LABELS = {
    "admin" => "超级管理员",
    "manager" => "管理员",
    "grade_director" => "年级主任"
  }.freeze

  MARKER = /\A\s*<!--\s*guide:roles=([a-z_,\s]+?)\s*-->\s*\z/.freeze
  HEADING = /\A(\#{2,3})\s+/.freeze

  attr_reader :role

  def initialize(markdown, role:)
    @lines = markdown.lines
    @role = role.to_s
    @marker_lines = {}
    @blocks = parse_blocks
  end

  def markdown
    @markdown ||= @lines.each_with_index.filter_map do |line, index|
      next if @marker_lines[index]
      next unless visible_lines[index]

      line
    end.join
  end

  # 当前角色看不到的章节（含被父章节隐藏的子章节）
  def filtered?
    @blocks.any? { |block| !block[:visible] }
  end

  def role_label
    ROLE_LABELS.fetch(@role, "当前账号")
  end

  private
    # 解析 ## / ### 标题，角色标注作用于该标题及其内容；未标注时继承父章节。
    def parse_blocks
      blocks = []
      stack = []
      pending_roles = nil
      in_fence = false

      @lines.each_with_index do |line, index|
        if line.lstrip.start_with?("```", "~~~")
          in_fence = !in_fence
          next
        end
        next if in_fence

        if (match = line.match(MARKER))
          pending_roles = match[1].split(",").map(&:strip).reject(&:empty?)
          @marker_lines[index] = true
          next
        end

        match = line.match(HEADING)
        next unless match

        level = match[1].length
        while stack.any? && stack.last[:level] >= level
          stack.pop[:finish] = index
        end

        parent = stack.last
        roles = pending_roles || parent&.dig(:roles) || [ "all" ]
        visible = roles.include?("all") || roles.include?(@role)
        visible &&= parent[:visible] if parent

        block = { start: index, level:, roles:, parent:, visible: }
        blocks << block
        stack << block
        pending_roles = nil
      end

      stack.each { |block| block[:finish] = @lines.length }
      blocks
    end

    # 父章节先标记，子章节后覆盖，保证被隐藏的小节不会随父章节一起露出。
    def visible_lines
      @visible_lines ||= begin
        flags = Array.new(@lines.length, true)
        @blocks.each { |block| flags.fill(block[:visible], block[:start]...block[:finish]) }
        flags
      end
    end
end
