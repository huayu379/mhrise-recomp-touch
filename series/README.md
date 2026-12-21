# v8.9 · 存档操作提示

区分已有存档和空位，按画面位置响应确定、返回和重新编辑角色。

基于上游 1.0.139，在上游根目录执行 `git apply /path/to/series/touch.patch`，再将本目录的 touch67.lua 和 layout1219.json 放入 android/assets/。构建时沿用仓库 build.sh 的 ab62 包名和 LUA_LAB=1 设置。自签名包无法覆盖发布版。
