# v8.10 · 自由支线任务

可点选任务行和放弃、承接、返回提示，关闭此页的滑动操作。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
