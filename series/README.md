# v8.17 · 远程武器准星修复

修复武器状态栏移动导致的准星右偏。弓、轻弩和重弩的准星保留游戏原生位置，弹药等状态栏单独调整。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
