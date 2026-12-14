# NetMeter · 网速监控

macOS 菜单栏实时网速小组件。原生 Swift 实现，**零第三方依赖**，编译后单个可执行文件约 200 KB，运行时内存占用约 20 MB。

菜单栏以**两行堆叠**显示实时速度，上行一行、下行一行，每行形如 `1.16M/s`：

```
1.16M/s   ← 下载
60.1K/s   ← 上传
```

点击展开面板可以看流量曲线、切换显示内容和刷新频率。

## 特性

- **菜单栏常驻**：不占 Dock，不出现在 `Cmd+Tab` 切换列表（`LSUIElement`）
- **实时速率**：默认 1 秒刷新，可选 0.5 / 1 / 2 / 5 / 10 秒共五档
- **省电**：想省电直接选 5 秒或 10 秒档即可（不设独立开关——它和调大间隔是同一件事，实测 10 秒档唤醒频率比 1 秒档低约 7 倍）
- **流量曲线**：面板顶部绘制最近 60 次采样的柱状曲线，标出峰值
- **两行堆叠显示**：上行/下行各占一行，带 `/s` 单位，纵向排列比单行横排省一半横向空间
- **固定宽度**：`monospacedDigitSystemFont` + 写死宽度，数字位数变化时不挤动旁边的图标
- **开机自启**：写入 `~/Library/LaunchAgents/com.cy27.netmeter.plist`，下次登录生效
- **设置持久化**：所有偏好通过 `UserDefaults` 保存，重启后保留

## 面板

```
┌─────────────────────────┐
│  ╱╲      最近 60 次采样   │
│ ╱  ╲___  的流量曲线       │
│ 峰值 11.4 KB/s           │
├─────────────────────────┤
│ 下载  1.16 MB/s          │
│ 上传  60.1 KB/s          │
├─────────────────────────┤
│ 显示内容      ▸ 上传+下载 / 仅下载 / 仅上传 │
│ 刷新频率      ▸ 0.5/1/2/5/10 秒            │
├─────────────────────────┤
│ 开机自动启动              │
│ 关于 网速监控             │
│ 退出                     │
└─────────────────────────┘
```

## 环境要求

- macOS 13.0 (Ventura) 或更高
- Xcode 命令行工具（`xcode-select --install`），只需 `swiftc`，不需要完整 Xcode

## 构建

```bash
git clone https://github.com/<your-name>/NetMeter.git
cd NetMeter
./build.sh
```

脚本会编译并组装出 `dist/NetMeter.app`，然后安装并启动：

```bash
cp -R dist/NetMeter.app ~/Applications/
open ~/Applications/NetMeter.app
```

也可以手动构建：

```bash
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
       Sources/NetMeter.swift -o build/NetMeter
```

> Intel 机器把 `arm64` 换成 `x86_64`，或直接用 `ARCH=x86_64 ./build.sh`。

首次运行若被 Gatekeeper 拦截，右键点击应用选「打开」即可（未做公证签名）。

## 项目结构

```
NetMeter/
├── Sources/
│   ├── NetMeter.swift      # 主程序（523 行，全部逻辑在此）
│   └── make_icon.swift     # 图标生成脚本
├── Resources/
│   ├── Info.plist          # Bundle 配置
│   └── AppIcon.icns
├── build.sh                # 一键构建
└── README.md
```

## 技术实现

| 环节 | 做法 |
|---|---|
| 取数 | `getifaddrs()` 遍历 `AF_LINK` 接口，累加 `ifi_ibytes` / `ifi_obytes` |
| 接口过滤 | 只统计 `en*`（Wi-Fi、以太网、USB 网卡），排除 `lo0`、`awdl0`、`utun` 等虚拟接口 |
| 速率 | 相邻两次采样的字节差 ÷ 时间差，再做 0.25/0.75 指数平滑 |
| 计数器回绕 | `ifi_ibytes` 是 32 位，回绕或接口重置时 `new < old`，按 0 处理 |
| 显示 | `NSStatusItem` 固定宽度 46pt；两行文字用自绘 `NSView` 逐行定位（`NSButtonCell` 的多行 `attributedTitle` 会裁掉字形顶部或整体下沉，不可控） |
| 曲线 | 自定义 `NSView`，`isFlipped` 坐标系，最新数据靠右对齐 |
| 点击穿透 | 状态栏自绘视图的 `hitTest` 返回 `nil`，鼠标事件落到按钮上正常弹菜单 |
| 省电 | ① 状态栏文字做内容签名比对，数字没变就不写 `attributedTitle`，省掉图层合成；② 菜单未展开时完全不更新面板文字与曲线；③ `Timer.tolerance` 取间隔的 20%（上限 2 秒）让系统合并唤醒；④ 采样间隔本身可选到 5/10 秒；⑤ 菜单展开时临时提速到 1 秒，收起即恢复 |

## 卸载

```bash
pkill -f "Applications/NetMeter.app"
rm -rf ~/Applications/NetMeter.app
rm -f ~/Library/LaunchAgents/com.cy27.netmeter.plist
defaults delete com.cy27.netmeter
```

## 已知限制

- 统计的是物理网卡总流量，VPN（`utun`）内部流量不单独计入
- 曲线只保留本次运行期间最近 60 个采样点，重启后清空
- 未做代码签名与公证，分发给他人时需对方手动放行

## License

MIT
