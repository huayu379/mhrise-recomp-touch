# v7.0 · 盾斧专属按键

新增盾斧按键布局，可按剑、斧形态自动切换，也可手动切换或关闭。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
