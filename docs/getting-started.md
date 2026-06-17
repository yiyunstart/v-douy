# 快速开始

## 环境要求

| 工具 | 版本 |
|------|------|
| macOS | 建议 Sonoma 或更高 |
| Xcode | 16.x（已验证 16.2） |
| iOS 部署目标 | 16.0+ |
| Apple 开发者账号 | 模拟器可选；真机需 Personal Team 或付费账号 |

## 获取代码

```bash
git clone <repo-url> ios-douy
cd ios-douy
```

## 打开工程

```bash
open LocalDouyin.xcodeproj
```

## 配置签名

1. 在 Xcode 中选择 **LocalDouyin** target
2. 打开 **Signing & Capabilities**
3. 勾选 **Automatically manage signing**
4. **Team** 选择你的 Apple ID（Personal Team）

当前工程预设：

| 配置项 | 值 |
|--------|-----|
| Bundle Identifier | `com.qitengfei.LocalDouyin` |
| Development Team | 按本机证书配置（如 `K5W88CM286`） |

!!! note "Team 未配置"
    若出现 `Signing requires a development team`，请到 **Xcode → Settings → Accounts** 登录 Apple ID，再在 Signing 页选择 Team。

## 运行

1. 选择 **iPhone 模拟器** 或已连接的真机
2. `Cmd + R` 运行

## 首次使用

应用启动后有三个 Tab：

| Tab | 操作 |
|-----|------|
| **播放** | 竖滑 Feed；初次为空需先在设置里添加内容 |
| **收藏** | 已收藏视频的 Feed |
| **设置** | 内容来源、播放选项、人员库与各 overlay 开关 |

推荐流程：

1. 进入 **设置 → 内容来源** → 授权 **相册视频** 或 **添加文件夹**
2. 在内容来源页点击 **刷新**，同步索引
3. 回到 **播放** Tab 上下滑动浏览
4. 可在设置中开启 **高能节选**、**人员库**、**Vision Lab** 等能力

### 人员库模型（可选）

首次编译前若安装包内缺少人脸模型，可在项目根目录运行：

```bash
bash scripts/ensure_bundled_models.sh
```

将生成 / 检查 ArcFace R50、SCRFD、InspireFace 等资源。buffalo_l 实验模型（det_10g · 106 点 · genderage）见 [人员库 v2 · 附录 C](person-library-v2.md#附录-cbundled-模型与脚本)。

## 命令行编译

模拟器：

```bash
xcodebuild \
  -project LocalDouyin.xcodeproj \
  -scheme LocalDouyin \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  build
```

真机（需已连接并信任开发者证书）：

```bash
xcodebuild \
  -project LocalDouyin.xcodeproj \
  -scheme LocalDouyin \
  -destination 'id=<DEVICE_UDID>' \
  -allowProvisioningUpdates \
  build

xcrun devicectl device install app \
  --device <DEVICE_UDID> \
  ~/Library/Developer/Xcode/DerivedData/LocalDouyin-*/Build/Products/Debug-iphoneos/LocalDouyin.app

xcrun devicectl device process launch \
  --device <DEVICE_UDID> \
  com.qitengfei.LocalDouyin
```

`xcrun xctrace list devices` 可查看已连接设备的 UDID。

## 构建文档站点

```bash
python3 -m venv .venv-docs
source .venv-docs/bin/activate
pip install -r requirements-docs.txt
mkdocs serve
```

浏览器访问 <http://127.0.0.1:8000> 预览文档。

生成静态站点：

```bash
mkdocs build
# 输出目录：site/
```

## 权限说明

应用会在 Info.plist 中声明相册访问用途：

> 用于播放相册中的本地视频。

文件夹访问通过 `UIDocumentPickerViewController` 获取用户授权，并使用 **Security-Scoped Bookmark** 持久化，无需额外 plist 键。
