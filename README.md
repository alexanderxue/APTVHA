# HomeAssistantTV — Apple TV 原生 Home Assistant 客户端

专为 **Apple TV（tvOS 17.0+）** 打造的纯原生 SwiftUI Home Assistant 客户端，零第三方依赖，深度适配 **Siri Remote 遥控器 Focus Engine**，支持局域网 WebSocket 实时状态同步、房间自动归类、灯具调光调色、空调温控、窗帘、媒体播放器、扫地机器人与多路摄像头大屏监控。

---

## 核心特性

- **100% 原生 tvOS SwiftUI 交互**：不依赖 tvOS 缺失的 `WKWebView` / `Slider` / `ColorPicker`，全部采用 tvOS 原生焦点卡片与定制步进条，遥控器方向键流畅无死角。
- **Siri 遥控器快捷操作**：
  - **方向键 / 触控板**：原生焦点高亮放大切换。
  - **点按确认键**：快速开关灯具/开关/风扇、触发场景与脚本、播放/暂停媒体。
  - **播放/暂停键（Play/Pause）**：聚焦任意设备卡片时按下，直接呼出该设备的**详细控制面板**（灯光亮度/色温/RGB 色彩预设、空调温度/模式/风速、窗帘精准开合、媒体音量与切歌、扫地机清扫/回充）。
  - **长按确认键**：呼出上下文菜单，一键收藏/取消收藏到首页。
  - **监控全屏模式**：点按任意摄像头进入大屏预览，遥控器 **左/右键无缝切换镜头**，确认键刷新，Menu 键返回。
- **自动房间归类**：通过 Home Assistant WebSocket 拉取 `area_registry`、`device_registry`、`entity_registry`，自动按家庭房间整理上千个实体，并默认隐藏已禁用/隐藏实体。
- **内置合规 tvOS 图标与 Top Shelf 资产**：提供纯 Python 标准库脚本 `scripts/generate_assets.py` 自动生成多层视差 `App Icon.imagestack` 与 `Top Shelf Image`。

---

## 一键云端编译 `.ipa`（GitHub Actions，无需本地 Mac）

本仓库已内置 `.github/workflows/build-tvos-ipa.yml`：

1. 在 GitHub 创建一个新仓库（建议设为 **Private** 或 Public 均可）。
2. 将本项目推送到 `main` 分支：
   ```bash
   git add .
   git commit -m "Initial HomeAssistantTV tvOS client"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库的 **Actions → Build tvOS IPA**，等待约 1–2 分钟构建完成。
4. 在本次运行的 **Artifacts** 区域下载 `HomeAssistantTV-unsigned-ipa`（解压得到 `HomeAssistantTV-unsigned.ipa`）。
   - 如果推送形如 `v1.0.0` 的 Git Tag，还会自动生成 GitHub Release 并附带 `.ipa` 下载链接。

---

## 使用 `atvloadly` 侧载到 Apple TV

1. 打开已部署的 `atvloadly` Web 界面（例如 `http://<你的NAS-IP>:5533`）。
2. 上传刚下载的 `HomeAssistantTV-unsigned.ipa`，选择已配对的 Apple TV 与签名账号/证书进行安装。
3. 首次在 Apple TV 打开 **Home Assistant** 后会自动进入「设置」页：
   - 填写你的 Home Assistant 地址（例如 `http://192.168.x.x:8123`）。
   - 填入在 HA 网页端左下角「个人资料 → 安全 → 长期访问令牌」生成的 Token（聚焦输入框时，用同一局域网下的 **iPhone 弹出“Apple TV 键盘”直接粘贴** 最省事）。
   - 点击 **保存并连接**，即可自动加载所有房间、设备与摄像头！

---

## 本地 Mac 编译（可选）

如果你手头有 Mac（已装 Xcode 与 Homebrew）：

```bash
python3 scripts/generate_assets.py
brew install xcodegen
xcodegen generate
open HomeAssistantTV.xcodeproj
```
直接在 Xcode 中选择你的 Apple TV 设备运行即可。
