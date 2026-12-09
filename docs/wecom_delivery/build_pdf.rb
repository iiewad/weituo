# frozen_string_literal: true

require "redcarpet"

abort "usage: ruby build_quote_pdf.rb <input.md> <output.html> [title]" if ARGV[0].nil? || ARGV[1].nil?
src = File.expand_path(ARGV[0], Dir.pwd)
title = ARGV[2] || "报价方案"
md = File.read(src)

renderer = Redcarpet::Render::HTML.new(
  hard_wrap: true,
  filter_html: false,
  safe_links_only: true,
  prettify: false
)

markdown = Redcarpet::Markdown.new(
  renderer,
  tables: true,
  fenced_code_blocks: true,
  autolink: true,
  strikethrough: true,
  no_intra_emphasis: true,
  lax_spacing: true
)

body = markdown.render(md)

html = <<~HTML
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>#{title}</title>
<style>
  @font-face {
    font-family: "DocCJK";
    src: url("file:///mnt/c/Windows/Fonts/msyh.ttc") format("truetype");
    font-weight: 400;
    font-style: normal;
  }
  @font-face {
    font-family: "DocCJK";
    src: url("file:///mnt/c/Windows/Fonts/msyhbd.ttc") format("truetype");
    font-weight: 700;
    font-style: normal;
  }
  @page { size: A4; margin: 16mm 15mm 17mm; }
  * { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; }
  body {
    font-family: "DocCJK", "Microsoft YaHei", "PingFang SC", sans-serif;
    font-size: 10pt;
    line-height: 1.72;
    color: #1f2937;
    -webkit-print-color-adjust: exact;
    print-color-adjust: exact;
  }
  h1 {
    font-size: 19pt;
    text-align: center;
    margin: 0 0 1mm;
    letter-spacing: 0.5px;
  }
  blockquote {
    margin: 5mm 0 7mm;
    padding: 4mm 5mm;
    background: #f5f8fd;
    border-left: 4px solid #2f6fed;
    border-radius: 3px;
    font-size: 9.2pt;
    color: #374151;
  }
  blockquote p { margin: 0; }
  h2 {
    font-size: 13pt;
    margin: 7mm 0 3mm;
    padding-left: 3mm;
    border-left: 4px solid #2f6fed;
    page-break-after: avoid;
  }
  h3 {
    font-size: 10.8pt;
    margin: 5mm 0 2mm;
    color: #0f172a;
    page-break-after: avoid;
  }
  p { margin: 2mm 0; }
  ul, ol { margin: 2mm 0 3mm; padding-left: 6mm; }
  li { margin: 1.2mm 0; }
  table {
    width: 100%;
    border-collapse: collapse;
    margin: 2.5mm 0 4mm;
    font-size: 9pt;
  }
  thead { display: table-header-group; }
  th {
    background: #eaf1fb;
    color: #0f172a;
    font-weight: 600;
    text-align: left;
  }
  th, td {
    border: 1px solid #d6dee9;
    padding: 2mm 2.4mm;
    vertical-align: top;
  }
  tr { page-break-inside: avoid; }
  hr {
    border: none;
    border-top: 1px solid #e5e7eb;
    margin: 6mm 0;
  }
  pre, code { font-family: "DocCJK", "DejaVu Sans Mono", monospace; }
  strong { color: #0f172a; }
  a { color: #2f6fed; text-decoration: none; }
</style>
</head>
<body>
#{body}
</body>
</html>
HTML

out = File.expand_path(ARGV[1], Dir.pwd)
File.write(out, html)
puts "HTML written: #{out}"
