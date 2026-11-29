# Be sure to restart your server when you modify this file.

# Version of your assets, change this if you want to expire all your assets.
Rails.application.config.assets.version = "1.0"

# Add additional assets to the asset load path.
# Rails.application.config.assets.paths << Emoji.images_path

# 手机端内置的 WeUI 样式（vendor/weui/weui.min.css），只在 layouts/mobile 里引用
Rails.application.config.assets.paths << Rails.root.join("vendor/weui")
