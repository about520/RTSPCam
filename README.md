# RTSPCam · iOS RTSP 摄像头监控

用 SwiftUI + MobileVLCKit 写的 iOS 摄像头客户端：RTSP 实时预览、局域网自动发现、ONVIF 自动取流、**ONVIF 云台控制**、多画面、截图、断线重连，并附带 GitHub Actions 自动打 IPA。

> 当前代码在 Windows 环境下编写，**尚未在 Mac / Xcode / GitHub Actions 中实际编译运行**。首次构建若遇到个别 API 或环境差异，按报错微调即可。

## 功能

- **RTSP 播放**：基于 MobileVLCKit（VLC 内核），支持 H.264 / H.265、TCP/UDP、带账号密码的地址。
- **云台控制（ONVIF PTZ）**：进入单路预览页后，视频下方是云台面板——上/下/左/右方向键（按住持续转动、松手停止）、红色停止键、放大/缩小（按住）、速度滑块（10%~100%）、自动列出的预置位按钮。
  - 流程：`GetServices / GetCapabilities` 解析 Media 与 PTZ 服务地址（失败时用 `/onvif/PTZ`、`/onvif/ptz_service`、`/onvif/media_service`、`/onvif/Media` 常见路径兜底）→ `GetProfiles` 取 ProfileToken → `GetPresets` 验证云台可用并加载预置位。
  - 命令：`ContinuousMove`（PanTilt + Zoom，空间为标准 VelocityGenericSpace）、`Stop`、`GotoPreset`；所有命令走串行队列，保证「按下→移动、松手→停止」不会被网络乱序颠倒。
  - 使用摄像头保存的用户名/密码走 WS-Security UsernameToken（SHA1 摘要）认证。账号为空时面板会提示先去编辑里填写。
- **局域网自动发现**（主页左上角雷达图标，或空列表里的「发现局域网设备」）：
  1. **ONVIF WS-Discovery**：向 `239.255.255.250:3702` 发组播 Probe，解析 `XAddrs` 与设备名；
  2. **RTSP 端口扫描**：并发探测当前 /24 网段的 `554 / 8554 / 10554`（不依赖组播，作为兜底）；
  3. 点开设备填账号密码后，可点 **ONVIF 自动获取 RTSP 地址**（会自动解析媒体服务地址），失败则用内置模板（海康 / 大华 / 通用 ONVIF）拼路径。添加时会自动带上设备的 ONVIF 服务地址，云台可直接用。
- **摄像头管理**：添加 / 编辑 / 删除，支持粘贴完整 `rtsp://` 地址自动解析；表单里有「云台（ONVIF）」一栏可手动填设备服务地址（留空默认 `http://IP/onvif/device_service`）。配置持久化到 App 沙盒。
- **实时预览**：单路 16:9 预览 + 状态提示（连接中 / 重连第 N 次 / 失败原因）、静音切换、截图保存到相册、手动重连。
- **断线重连**：码流中断或连接失败自动重试（退避 1s→6s，最多 5 次），12s 连接超时看门狗。
- **多画面**：2×2 网格同时看 4 路，可自选摄像头与顺序。
- **深色界面**，iPhone / iPad 通用，支持横竖屏。

## 目录结构

```
RTSPCam/                               # ← 这个文件夹就是 GitHub 仓库根目录
├── .github/workflows/build-ipa.yml    # GitHub Actions：云端构建未签名 IPA
├── project.yml                        # XcodeGen 工程描述
├── Podfile                            # CocoaPods 依赖：MobileVLCKit
├── README.md
└── RTSPCam/
    ├── Info.plist                     # 本地网络 / 相册权限、ATS、方向
    ├── App/RTSPCamApp.swift
    ├── Models/
    │   ├── Camera.swift               # 模型、RTSP 地址组装/解析、通道模板、onvifEndpoint
    │   └── CameraStore.swift          # 列表持久化（cameras.json）
    ├── Player/
    │   ├── CameraPlayer.swift         # VLC 封装：连接、重连、状态机、截图
    │   └── PlayerSurface.swift        # UIViewRepresentable
    ├── Services/
    │   ├── DiscoveryService.swift     # WS-Discovery 组播 + 网段 RTSP 端口扫描
    │   ├── ONVIFClient.swift          # 服务解析、GetProfiles/GetStreamUri、PTZ 全套 SOAP
    │   └── PTZController.swift        # 云台控制器：连接流程、串行命令队列、预置位
    ├── Utils/RegexUtil.swift
    └── Views/
        ├── CameraListView.swift
        ├── CameraFormView.swift
        ├── LiveView.swift             # 单路预览页（视频 + PTZPanel + 信息）
        ├── CameraLiveView.swift       # 可复用播放视图
        ├── PTZPanel.swift             # 云台面板 + HoldButton（按住/松手手势按钮）
        ├── MultiGridView.swift
        ├── DiscoveryView.swift
        └── DeviceProvisionView.swift
```

## 方式一：在 Mac 上本地构建

需要 macOS + Xcode 15 或更新：

```bash
brew install xcodegen cocoapods
cd RTSPCam
xcodegen generate
pod install
open RTSPCam.xcworkspace      # 注意是 .xcworkspace
```

Xcode 里选 `RTSPCam` target → Signing & Capabilities 选你的 Team（必要时改 Bundle Identifier）→ 选真机/模拟器 ⌘R。首次进发现页/预览页要允许「本地网络」，第一次截图要允许相册写入。

不想用 XcodeGen 的话：新建 SwiftUI App 工程（名 `RTSPCam`，iOS 16），把 `RTSPCam/RTSPCam/` 下的 `App Models Player Services Utils Views` 拖进工程，用仓库的 `Info.plist` 覆盖模板的，再放 `Podfile` 执行 `pod install`。

## 方式二：GitHub Actions 云端出 IPA

工作流已写在 `.github/workflows/build-ipa.yml`，触发方式：push 到 `main`/`master`，或在仓库 Actions 页面手动点 **Run workflow**。

**前提：仓库根目录必须是本工程的 `RTSPCam/` 文件夹内容**（即根目录能直接看到 `project.yml`、`Podfile`、`RTSPCam/`）：

```bash
cd RTSPCam
git init
git add .
git commit -m "RTSPCam: RTSP viewer with ONVIF discovery and PTZ"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

工作流做的事（`macos-15` runner）：装 XcodeGen + CocoaPods → `xcodegen generate` → `pod install` → `xcodebuild` Release 真机 arm64 构建（`CODE_SIGNING_ALLOWED=NO` 不签名）→ 把 `.app` 装进 `Payload/` 打成 `RTSPCam-unsigned.ipa` → 上传为 Actions artifact。

拿到 IPA：仓库 → Actions → 点最新一次运行 → 页面底部 **Artifacts** 下载 `RTSPCam-unsigned-ipa`，解压得到 `RTSPCam-unsigned.ipa`。构建失败时同页面还能下载 `build-log` artifact 看具体报错。

**必须知道的限制**：

- 这个 IPA 是**未签名**的，不能直接拖进 iPhone 安装。用 **Sideloadly / AltStore / 爱思助手** 等工具用自己的 Apple ID 重签后安装（免费账号 7 天有效期，需每 7 天重签；付费开发者账号 1 年），或者用 TrollStore 之类安装。
- iOS 上长期稳定安装需要 Apple 开发者证书。若你把证书导出成 `.p12` 和描述文件放进 GitHub Secrets，可以再加一步 `xcodebuild -exportArchive` 出已签名 IPA；需要的话把证书配置方式告诉我，我把签名步骤补进工作流（证书不要直接发在对话里）。
- GitHub 免费额度：macOS runner 私有仓库按 10 倍计费，公开仓库免费；一次构建约 5~10 分钟（CocoaPods 首次拉取较慢）。

## 云台使用说明与排查

1. 摄像头需在网页后台开启 **ONVIF** 并创建/使用有 PTZ 权限的账号（海康：配置 → 网络 → 高级配置 → 集成协议 → 启用 ONVIF，再建用户；大华类似）。
2. 在 App 里通过「发现设备」添加的摄像头会自动带上 ONVIF 服务地址；手动添加的摄像头留空即可，程序会用 `http://IP/onvif/device_service` 再解析真实 PTZ 地址；若摄像头 HTTP 端口不是 80，就在编辑页「云台（ONVIF）」里填完整地址（如 `http://192.168.1.64:8080/onvif/device_service`）。
3. 面板提示「请先填写 ONVIF 账号密码」→ 去编辑页补账号密码（用户名不能为空；有些摄像头 ONVIF 账号和网页登录账号是分开的）。
4. 面板提示「云台不可用：设备拒绝请求：…」→ 账号无 PTZ 权限、ONVIF 未开启、或该设备是固定枪机没有云台。
5. 方向反了/只能左右不能上下 → 不同厂商对 PanTilt 正方向与速度范围的定义略有差异，主流设备（海康、大华、宇视）按标准 x 正向右、y 正向上；若你的设备相反，把 `PTZPanel.swift` 里对应 `startMove` 的 `pan:`/`tilt:` 取反即可。
6. 预置位列表来自设备当前已配置的预置位（`GetPresets`）；没有预置位就不显示这一行，预置位的增删仍在摄像头网页后台设置。

## 常见摄像头 RTSP 地址

| 品牌 | 主码流 | 子码流 |
| --- | --- | --- |
| 海康威视（新固件） | `/Streaming/Channels/101` | `/Streaming/Channels/102` |
| 海康威视（旧固件） | `/h264/ch1/main/av_stream` | `/h264/ch1/sub/av_stream` |
| 大华 | `/cam/realmonitor?channel=1&subtype=0` | `/cam/realmonitor?channel=1&subtype=1` |
| 通用 ONVIF | `/onvif1`（或直接让 ONVIF 自动获取） | — |

端口默认 554，账号密码填摄像头后台账号（海康常见 `admin`）。

## 其他注意事项

- **组播权限**：iOS 14+ 发送组播需要 `com.apple.developer.networking.multicast` entitlement。没有时 WS-Discovery 会自动跳过，由端口扫描兜底（能发现 IP 与端口，但不知道品牌，需要在添加页选模板或用 ONVIF 自动取流）。申请方式：Apple Developer 后台为 App ID 勾选 Multicast Networking 并说明用途，再加到 Xcode Capability。
- **iOS 的 AVPlayer 不支持 RTSP**，播放必须依赖 MobileVLCKit；`pod install` 失败多半是网络问题。
- **模拟器架构**：部分 MobileVLCKit 版本缺 Apple Silicon 模拟器切片，链接报错就选真机；云台/发现同样建议真机测。
- **黑屏/一直转圈**：确认手机与摄像头同 Wi‑Fi 且未开 AP 隔离/访客网络；核对账号密码里的 `@ : / ?` 等特殊字符（已做百分号编码）；把缓存调小（100~300ms）降延迟，网络差时调大更稳。
- **多画面性能**：4 路同时解码会发热耗电，建议多画面用子码流，单画面再看主码流。
- **密码存储**：随配置明文保存在 App 沙盒 `Application Support/cameras.json`，正式使用建议改存 Keychain。
- **截图**：通过 `saveVideoSnapshot` 写临时 PNG 再存相册，需要「照片-添加」权限；模拟器上结果可能为空。
- **未验证项**：Xcode 编译、真机运行、真实摄像头取流与 PTZ 联调、GitHub Actions 实际运行均未执行（本机 Windows、无 Mac 与 GitHub 凭据）。源码已做静态自查：地址编解码往返、XML 正则边界、SOAP 故障识别、云台命令顺序串行化。
