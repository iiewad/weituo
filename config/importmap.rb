# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin "daisyui" # @5.5.17

# 手机端 /m 独立入口：只加载 WeUI 页面需要的控制器
pin "mobile"
pin_all_from "app/javascript/mobile/controllers", under: "mobile/controllers"

pin "trix"
pin "@rails/actiontext", to: "actiontext.esm.js"
