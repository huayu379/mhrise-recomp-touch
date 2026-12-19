# 触屏版源码

在 [mhrise-recomp 1.0.139](https://github.com/klark231/mhrise-recomp/tree/250a957b886c43a34bcd17e6a03fae79dcf6e46c) 上应用 [触控补丁](touch.patch)，将 [HUD 脚本](touch67.lua) 和 [默认布局](mhrise-touch-layout-1219.zip) 打入 APK。首次启动读取内置布局，已有布局的用户保留原设置。

在 Linux 上准备 Git、JDK 17、CMake、Make、Python 3、Lua 5.4、curl、zip、unzip、xz，以及 Android SDK 33、Build Tools 35.0.0 和 NDK 28.2.13676358。设置 ANDROID_HOME，在仓库根目录执行下面的命令。

```bash
bash build.sh 6.16
```

构建结束后终端会显示 APK 路径。自签名版本不能直接覆盖其他签名的安装包。

感谢上游作者与贡献者。项目采用 [GPL-3.0-or-later](../LICENSE)，另见[上游第三方声明](https://github.com/klark231/mhrise-recomp/blob/250a957b886c43a34bcd17e6a03fae79dcf6e46c/THIRD_PARTY_NOTICES.md)。
