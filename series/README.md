# v8.4 · 加工店武器分类

改进武器分类网格的坐标换算和选中状态识别，覆盖 14 种武器。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
