# v8.11 · 是与否弹窗

按弹窗实际位置处理是、否选项，切换选项后确认，避免点击穿透。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
