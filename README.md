# FishingFloatGuard（漂相警报）

iPhone 实时浮漂漂相监测 APP：相机锁定漂尖，检测到「下顿（正口）」或「反复上下（试探）」立即声音 + 震动报警。专为 TrollStore（巨魔）安装设计，**未签名 IPA**，无需开发者证书。

## 获取 IPA

推送到 `main` 后 GitHub Actions 会自动编译（macOS 环境，约 5-10 分钟）：

1. 打开仓库 **Actions** 标签页，等待 `Build iOS App` 变绿。
2. 两种下载方式任选：
   - **Releases** → `latest` 预发布 → 下载 `FishingFloatGuard.ipa`（免登录，推荐）
   - Actions 运行详情页底部 **Artifacts** → `FishingFloatGuard-ipa`
3. 把 `.ipa` 发到 iPhone，用 **TrollStore** 打开安装。

## 使用方法

1. 安装后启动，允许相机权限。
2. 点右上角 **「框选漂尖」**，在画面中拖动框住浮漂的漂尖，松手开始跟踪。
3. 青色跟踪框会实时锁定漂尖；状态条显示当前漂相：
   - 🟢 监测中
   - 🟡 有口！试探中（黄色横幅 + 短提示）
   - 🔴 下顿！正口（红色横幅 + 声音 + 强震动，点「知道了」停止）
4. 底部滑块可调「下顿阈值 / 试探阈值」：误报多调高，漏口多调低。
5. 钓鱼过程中自动保持屏幕常亮。

## 技术方案

| 模块 | 实现 |
|------|------|
| 相机流 | `AVCaptureSession` + `AVCaptureVideoDataOutput`，1080p，分析频率 15fps 省电 |
| 目标跟踪 | `VNTrackObjectRequest`（Vision），锁定框选区域，无需训练模型 |
| 漂相分析 | `BiteAnalyzer`：2 秒窗口单向位移 ≥ 阈值且方向一致率 ≥ 72% → 下顿；2.5 秒窗口往复 ≥ 3 次且幅度 ≥ 阈值 → 试探 |
| 报警 | `AVAudioPlayer` 提示音 + `kSystemSoundID_Vibrate` + `UIImpactFeedbackGenerator(.heavy)`，1.4s 循环直至确认 |
| 坐标换算 | 处理 `resizeAspectFill` 宽高比裁切，屏幕框选 ↔ Vision 归一化坐标双向映射 |

## 从源码本地编译（有 Mac 时）

```bash
brew install xcodegen
xcodegen generate
open FishingFloatGuard.xcodeproj   # 连接 iPhone，直接 Run
```

## CI 说明

- 工作流：`.github/workflows/build.yml`（push 自动触发，也可手动 Run workflow）
- 产物为 **未签名 IPA**（`CODE_SIGNING_ALLOWED=NO` + `ldid -S` 伪签），TrollStore 直接安装
- 编译失败时会在 Artifacts 中生成 `build-log` 供排查
