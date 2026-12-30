# 专注环 FocusLoop

macOS 菜单栏专注计时应用。原生 SwiftUI + AppKit 实现，零第三方依赖，只用 Command Line Tools 就能构建，不需要完整 Xcode。

<img src="docs/hero.png" width="520" alt="专注环界面">

## 功能

- **菜单栏圆环**：空闲时一整圈绿环，专注时绿色进度弧，休息时蓝色，暂停变黄；正计时每满一小时圈内显示小时数，旁边显示时间
- **倒计时 / 正计时**：
  - 倒计时：专注 → 休息 → 专注，循环往复；只有一种休息时长，不区分长短休，也不分组
  - 正计时：不设目标、可持续计时，一小时一圈，超过一小时圈内显示已完成小时数（最多显示 10），开始新的一圈；点「结束」把实际专注时间记进统计
- **初始状态**：倒计时界面直接显示默认专注时长，只居中显示「开始」；开始后才出现「暂停 / 放弃」
- **统计**：
  - 图表上方显示周期内的总专注时长、倒计时/正计时分项、日均和专注次数
  - 日视图：横轴 0–24 小时，纵轴专注分钟数，按小时显示倒计时/正计时堆叠柱状图
  - 周视图：最近 7 天，横轴为日期，纵轴为 00:00–24:00 的时间轴，显示每天专注时段
  - 月视图：最近 31 天，同样以时间轴展示每天的专注时段
  - 顶部可切换 日/周/月 并用左右箭头翻页；汇总显示日均（或当日）专注时长及倒计时/正计时分项
- **精确记录**：专注按秒累计，并记录每次专注的时间段；旧版统计数据自动迁移
- **时长可手动输入**：专注、休息、正计时一圈时长可直接键入数字，回车生效，也可用步进器微调
- **提示音**：阶段结束时播放系统提示音（Glass），可关闭
- **系统通知**：专注结束带「跳过休息」、休息结束带「继续专注」按钮，可关闭
- **开机自启**：设置里一键开关，优先用 `SMAppService` 注册登录项，失败自动回退到 LaunchAgent
- **暂停 / 继续 / 放弃 / 跳过休息；放弃需二次确认**
- **URL 协议**：`focusloop://startstop`、`show`、`stats`、`settings`、`skip`、`reset`、`loginon`、`loginoff`、`quit`

## 统计图预览

| 周视图 | 月视图 | 日视图 |
|---|---|---|
| ![周](docs/stats-week.png) | ![月](docs/stats-month.png) | ![日](docs/stats-day.png) |

## 构建与安装

```bash
./build.sh            # 产出 build/FocusLoop.app（arm64 + x86_64 通用）
./build.sh --install  # 额外安装到 ~/Applications/FocusLoop.app
open ~/Applications/FocusLoop.app
```

要求：macOS 13+，已安装 Command Line Tools（`xcode-select --install`）。脚本用 `swiftc` 直接编译、手工组装 `.app`、ad-hoc 签名，全程不调用 Xcode。

重新生成应用图标（需要带 Pillow 的 Python）：

```bash
python3 make_icon.py
```

## 使用

| 操作 | 效果 |
|---|---|
| 左键点菜单栏图标 | 打开/关闭面板 |
| 右键点菜单栏图标 | 上下文菜单（开始、跳过、统计、设置、退出） |
| 面板「计时」页 | 倒计时/正计时切换、大圆环、暂停、放弃或结束正计时 |
| 面板「统计」页 | 日/周/月专注统计与时间轴图 |
| 面板「设置」页 | 专注、休息、正计时一圈时长、开机启动、提示音、系统通知、菜单栏倒计时、休息后停止 |

## 发布（暂不上传）

```bash
./release.sh    # 编译 + 打包，产出 dist/FocusLoop-<version>.zip 和 .sha256
```

公开发布前建议用 Developer ID 签名并公证：

```bash
codesign --force --deep --options runtime \
  --sign "Developer ID Application: YOUR NAME (TEAMID)" build/FocusLoop.app
ditto -c -k --keepParent build/FocusLoop.app FocusLoop.zip
xcrun notarytool submit FocusLoop.zip --keychain-profile "AC_PASSWORD" --wait
xcrun stapler staple build/FocusLoop.app
```

## 数据位置

- 按天统计：`~/Library/Application Support/FocusLoop/stats.json`
- 专注时间段记录：`~/Library/Application Support/FocusLoop/records.json`
- 偏好：`defaults read local.focusloop`
- 首次运行时会从旧版的数据目录和偏好域迁移数据

## 代码结构

```
Sources/
  main.swift          NSApplication 启动
  AppDelegate.swift   状态栏项、弹窗、右键菜单、URL 协议
  TimerEngine.swift   状态机 + 倒计时/正计时 + 专注时间段记录
  Settings.swift      UserDefaults 绑定
  StatsStore.swift    按天统计 + 时间段记录 + JSON 持久化
  LoginItem.swift     开机自启（SMAppService + LaunchAgent 回退）
  Notifier.swift      系统通知 + 提示音
  Support.swift       菜单栏圆环绘制、时间格式化、配色
  PopoverRoot.swift   面板容器与标签栏
  TimerView.swift     计时页
  StatsView.swift     统计页（日/周/月图表）
  SettingsView.swift  设置页
```

计时用 `DispatchSourceTimer` 每 200ms 触发，但剩余时间由「结束时刻 − 当前时刻」算出，不累加 tick，所以休眠唤醒、定时器被延迟都不会累积误差；超时超过 3 分钟则判定为长时间休眠，直接回到空闲而不是连跳两个阶段。
