# MH Rise Recomp Touch

在 Android 上用触屏控制冲刺和快捷轮盘，并查看帧率、GPU 耗时与温度。这里维护相对 [klark231/mhrise-recomp v1.0.139](https://github.com/klark231/mhrise-recomp/tree/250a957b886c43a34bcd17e6a03fae79dcf6e46c) 的非官方源码补丁。感谢上游作者和贡献者。

## v6.14 触控与 HUD 测试版

基于 v6.6 NoCSV ab62，推荐搭配 [1219 触控布局](v6.14/mhrise-touch-layout-1219.zip)。保留实时性能栏，关闭 CSV 记录。道具轮盘、快捷栏、角色状态、怪物头像和采集提示已按手机横屏布局调整。**地图切换仍待真机确认。**

[预发布安装包](https://github.com/huayu379/mhrise-recomp-touch/releases/tag/v6.14) · [安装、操作、测试进度与构建说明](v6.14/README.md) · [源码补丁](v6.14/touch.patch) · [HUD 脚本](v6.14/touch67.lua)

## 历史对照版 v6.2 和 v7.2

以下 CSV 操作与对照测试适用于这两个历史版本。

| 版本 | 源码 | 适用场景 |
| --- | --- | --- |
| V6.2 | [触控与监测](01-touch-and-metrics.patch) | 保留 139 的绘制逻辑，作为对照 |
| V7.2 | V6.2 加 [Vulkan 改动](02-vulkan.patch) | 复用索引缓冲区绑定，合并相邻的图形描述符集绑定 |

两版包名独立，可以同时安装。首次启动需分别授权、选择自己准备的游戏数据，并按需导入触控布局。若共用数据目录，请先备份存档，避免同时运行两个版本。项目不提供游戏、密钥或存档。

## 怎么用

- 左摇杆向前推可触发冲刺，设置中可调整距离和奔跑锁定。快捷轮盘支持滑动选择和回到中心取消，翔虫组合键可调整提前量。
- 横向性能栏空间不足时按指标换行，保留所选字号。GPU EST 是根据 GPU 帧耗时和真实帧率计算的时间占比估算，不能当作整机 GPU 使用率。
- 进入游戏后自动记录。到达固定场景后，在「性能监视」中点「5 秒后重新记录」，返回游戏。切到后台会停止本段记录，恢复时另建文件。
- CSV 保存在游戏数据目录的 `PerformanceLogs/` 下，文件名包含版本号和时间。记录保存在本地。无法读取的数据留空。

## 如何比较

用同一设备、帧率上限、画质、场景和镜头，预热后在接近的起始温度下各跑 20 至 30 分钟。交换顺序再测一次。注意菜单和加载画面也会被记录。没有真机对照数据前，V7.2 的功耗和帧率收益仍待验证。

| CSV 列 | 含义 |
| --- | --- |
| avg_fps / last600_fps | 累计平均真实帧率和最近约 10 分钟平均值，不计生成帧 |
| low1_fps | 帧间隔第 99 百分位附近的倒数，至少收集 100 个间隔后显示 |
| first_below40_30s_s | 首次连续约 30 秒采样帧率低于 40 的起点，单位为秒 |
| gpu_busy_pct / gpu_est_pct / gpu_ms | 驱动读数、时间占比估算、平均 GPU 帧耗时 |
| heat_pct / soc_c / battery_c | 系统热压力百分比、芯片热区温度和电池温度（摄氏度） |
| discharge_w | 未接电源时用电池电压与放电电流估算的整机功率，单位为瓦 |
| frame_overflow | 为 1 时帧间隔统计不完整，停止报告本段 low1_fps |

## 从源码构建

建议使用 Ubuntu 24.04、Git、JDK 17、CMake、Make、Python 3、curl、zip、unzip 和 xz。安装 Android SDK 的 platform android-33、build-tools 35.0.0 及 NDK 28.2.13676358，设置 ANDROID_HOME。项目路径请避免空格。以下命令在本仓库根目录执行。

```bash
bash build.sh 6.2 --check
bash build.sh 7.2 --check
bash build.sh 6.2
bash build.sh 7.2
```

每次命令都在 build 下创建独立目录，下载并核对上游提交，应用补丁并运行模拟统计测试。带 --check 的命令到此结束。完整构建还会下载依赖、构建 FFmpeg、启用 Lua 并输出 APK 路径。默认使用本机 Android 调试密钥签名，无法覆盖其他签名的同包名应用。请勿提交密钥或密码。

## 改动记录和许可

- 1.0.138 阶段开发了触控、GPU 监测、自动记录和渲染实验。仓库以迁移后的 139 为首个公开基线。
- 1.0.139 保留上游滑动镜头、温度显示、计算管线复用与动态偏移检查。两个补丁分别维护公共功能与额外的渲染改动。

本仓库补丁与脚本采用 [GPL-3.0-or-later](LICENSE)。原项目及第三方代码的归属和许可见[上游声明](https://github.com/klark231/mhrise-recomp/blob/250a957b886c43a34bcd17e6a03fae79dcf6e46c/THIRD_PARTY_NOTICES.md)。
