# RetroLiveApp

RetroLive 为旧款 iPhone 带来实况照片拍摄功能，并允许将其导入到现代 iPhone 中。

本项目由两部分组成：

- 用 Objective-C 编写的传统相机应用，能够拍摄独立的 JPEG 图像和短视频片段
- 现代 SwiftUI 导入器，可通过本地网络发现相机、验证下载的文件、组装实况照片，并将其保存到照片库

RetroLive 仍在积极开发中。协议、存储、传输和导入路径已实现，并通过主机或模拟器测试覆盖，但旧版 iOS 工具链构建和完整的双设备工作流仍需要真实设备验收。依赖它保存不可替代的照片之前，请先阅读[项目状态](#项目状态)。

## 功能特性

- iOS 6 和 iOS 7/8 时代的传统相机界面
- 独立的全分辨率 JPEG 拍摄，配合以快门事件为中心的视频片段
- 支持 `4:3`、`1:1` 和 `16:9` 画幅，无需修改相机端的原始文件
- 带有静态图像和动态回放功能的资源库
- 通过本地网络的显式六位数配对
- Bonjour 服务发现和版本化的只读 HTTP API
- Legacy 和 Classic 相机可通过同一套配对局域网 API 从另一台正在共享的 RetroLive 相机接收素材
- 支持字节长度和 SHA-256 校验的可恢复下载
- 具有重启恢复功能的持久化序列批量导入队列
- 导入存储预检、使用情况报告和安全的本地缓存清理
- 实况照片元数据组装和 PhotoKit 导入
- 保存到照片库时保留拍摄日期和源元数据
- 动态拍摄不可用时的仅照片回退方案
- 英语、简体中文、繁体中文（台湾、香港，保留通用繁体以兼容旧版 iOS）、日语、法语、西班牙语和阿拉伯语本地化

## 应用和兼容性

| 图标 | 目标 | 用途 | 最低系统版本 | 构建工具链 |
| ---- | ---- | ---- | ------------ | ---------- |
| <img src="design/app-icons/RetroLiveCamera-Legacy-master.png" alt="RetroLiveCamera 应用图标" width="96"> | `RetroLiveCamera` | iOS 6 风格的相机和本地资源服务器 | iOS 6.0 | 需要归档的 Xcode/iOS 6 SDK 以进行真实设备构建 |
| <img src="design/app-icons/RetroLiveClassic-master.png" alt="RetroLiveClassic 应用图标" width="96"> | `RetroLiveClassic` | 使用相同拍摄和存储核心的 iOS 7/8 时代相机 | iOS 7.0 | 使用能够为目标设备构建和签名的工具链 |
| <img src="design/app-icons/RetroLiveImporter-master.png" alt="RetroLiveImporter 应用图标" width="96"> | `RetroLiveImporter` | 发现相机、下载资源并将其导入照片库 | iOS 17.0 | 支持 Swift 6 的当前 Xcode |

两个相机目标都使用 Objective-C 和 ARC。导入器是一个 SwiftUI 应用。现代 Xcode 可以检查和主机端校验大部分相机源码，但无法证明 iOS 6 二进制能在同期硬件上正确构建、安装或运行。

## 工作原理

1. 相机拍摄 `photo.jpg` 和快门事件邻近的视频片段 `motion.mov`
2. 将媒体和 `manifest.json` 写入临时资源目录，验证并原子性提交资源
3. 导入器与相机配对并下载不可变资源，验证其声明的字节长度和 SHA-256 哈希。Legacy 和 Classic 相机接收端也使用同一套 API，校验后将素材提交到自己的本地资源库
4. 对于包含动态片段的资源，导入器在提交给 PhotoKit 前会在单独的工作副本中写入共享内容标识符和静态图像时间元数据；仅照片资源则作为普通照片导入

相机上的原始文件和已验证的下载缓存永远不会被就地修改。跨设备协议在[协议 V1](docs/reference/protocol-v1.md)中描述，`protocol/manifest.schema.json` 为清单规范。

## 从源代码构建

### 克隆仓库

```sh
git clone https://github.com/iamStephenFang/RetroLive.git
cd RetroLive
```

仓库不需要额外安装依赖或执行初始化步骤。

### 现代导入器

目前暂不提供 `RetroLiveImporter` 的预编译 IPA。请使用你自己的 Apple 开发者账户从源代码自行构建并签名，然后再安装到 iPhone 上。

1. 用当前版本的 Xcode 打开 `modern-importer/RetroLiveImporter.xcodeproj`。
2. 选择 `RetroLiveImporter` 目标。
3. 在**签名与能力**中选择你的开发团队。如果你的账户无法签名 `com.retrolive.importer`，请更改包标识符。
4. 选择运行 iOS 17 或更高版本的 iPhone，然后运行应用。
5. 在提示时允许本地网络和照片访问权限。

导入器可以在模拟器中构建，但 Bonjour、本地网络传输、PhotoKit 持久化和实况照片回放建议在 iPhone 真机上进行测试。

### 传统和经典相机

传统相机目标需要能够为目标设备构建并签名的工具链。请先阅读[传统构建环境说明](docs/guides/ios-6-build-environment.md)。

1. 如果使用现代 Mac 编辑、另用隔离的归档工具链 Mac 构建，请遵循[传统 Mac 同步和构建指南](docs/guides/legacy-mac-sync-build.md)。
2. 用适合目标设备的工具链打开 `legacy-camera/RetroLiveCamera.xcodeproj`。
3. 选择 `RetroLiveCamera` 或 `RetroLiveClassic` 方案。
4. 配置签名身份，必要时配置唯一的包标识符。
5. 在真实 iPhone 上构建并运行。当系统请求时，授予相机、麦克风和本地网络访问权限。

对于已越狱的设备，可以参考[实验性 Apple Silicon 构建指南](docs/guides/modern-legacy-build.md)，直接在现代 Mac 上构建并通过 Wi-Fi 或 USB 安装 IPA。

## 使用方法

### 在旧 iPhone 上拍摄

1. 打开相机应用，从画幅控制中选择 `4:3`、`1:1` 或 `16:9`。
2. 使用快门按钮拍摄资源。动态拍摄会在后台开始；如果无法生成有效的片段，RetroLive 会将 JPEG 保留为仅照片资源。
3. 点击缩略图按钮打开相册，选择项目查看静态图像，以及在可用时查看动态片段。

> 拍摄的资源保留在 RetroLive 内。相机应用不会直接将其添加到系统相机胶卷。

### 从旧 iPhone 共享

1. 将两部 iPhone 连接到同一受信任的 Wi-Fi 网络。
2. 打开相机的本地库。
3. 点击导航栏中的传输按钮。
4. 在顶部选择**发送**，点击**开始共享**并保持此屏幕打开。记下六位数配对码。

共享会通告 `_retrolive._tcp.` Bonjour 服务，仅公开已提交的资源。相机在连接后显示配对设备。停止共享或将相机应用发送到后台会使临时会话令牌失效；返回时，RetroLive 会说明共享已停止，必须再次启动。

### 在另一台旧 iPhone 上接收

1. 在发送相机的传输页顶部选择**发送**，点击**开始共享**，记下六位数配对码。
2. 在接收的 Legacy 或 Classic 相机上打开本地库，点击传输按钮，然后在顶部分段控件中切换到**接收**。
3. 选择发送相机，输入六位数配对码，然后点击要接收的素材。切换到接收会停止该相机上正在进行的共享，一次只下载一个素材；保持两个应用都在前台并连接同一 Wi-Fi 网络。
4. 接收到的素材会出现在接收相机的库中并标记为**已在图库**，避免重复添加。如果 Wi-Fi 断开或共享会话过期，可重试该行或在发送端重新开始共享。

> [!IMPORTANT]
> 相机传输使用经过身份验证但未加密的 HTTP。建议仅在受信任的本地网络上使用，完成后停止共享，不要将其端口暴露到互联网。

### 在现代 iPhone 上导入

1. 在导入器中打开「设备」。
2. 扫描相机共享页上的二维码并确认，或从附近设备中选择相机，手动输入六位配对码。
3. 开启「记住此设备」后，相机重启共享也能免输码重连。旧版相机仅支持临时会话。
4. 打开资源预览，然后选择**导入到照片**。保持两个应用都可用，直到下载和导入完成。
5. 使用「图库」标签浏览 RetroLive 导入的资源，或打开照片应用验证导入的照片或实况照片。

导入器使用系统的「设备」「图库」「设置」标签页。在 iOS 26 及更高版本上，「图库」和「设置」属于同一个 Liquid Glass 标签组，「设备」是右侧独立的标签，点击后切换到设备页面。较早的系统保留普通的三标签页布局。

## 故障排查

如果发现失败，确认两台设备连接到同一 Wi-Fi 网络，两个应用都已启用本地网络权限，共享仍在运行，并且网络没有隔离无线客户端。

## 项目状态

仓库包含已实现的协议、拍摄/存储、本地传输、已验证下载、组装和导入路径。当前自动化覆盖包括共享清单测试数据目录、资源事务、传输路由、分页和字节范围、校验和验证/可恢复下载、纵横比几何、生成的 JPEG/MOV 组装和导入历史恢复。

以下检查仍需依赖硬件或环境：

- 使用归档 Xcode 和 SDK 的真实 iOS 6 构建；
- 真实相机定时、音频、方向、中断、低存储和持续拍摄行为；
- 每个目标传统设备和操作系统版本上的 UI 样式；
- 物理设备之间的 Bonjour 发现和传输，包括被中断的 Wi-Fi 和拍摄/下载并发；以及
- 物理现代 iPhone 上的 PhotoKit 持久化和实况照片回放。

详细的验收标准由[验证指南](docs/reference/verification-guide.md)链接的功能规范所有。

## 贡献和支持

欢迎通过 [GitHub Issues](https://github.com/iamStephenFang/RetroLive/issues) 提交错误报告和专注的拉取请求。请包含目标、Xcode 构建、iPhone 型号、iOS 版本、重现步骤和相关日志。对于相机、网络或实况照片相关更改，请说明你实际执行了哪些模拟器、主机或物理设备检查。

提出更改前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。[文档指南](docs/README.md)列出了当前规范、参考文档、构建指南和历史记录，[验证指南](docs/reference/verification-guide.md)索引了各项检查。安全问题请按照 [SECURITY.md](SECURITY.md) 中的私下报告流程提交，不要在公开 Issue 中附上漏洞细节或个人媒体。

## 许可证

RetroLive 的原创源代码和文档采用 [MIT License](LICENSE) 开源。

第三方材料不会自动纳入 MIT License。特别是 Apple 系统界面图像适用单独的许可条款，详见[第三方声明](THIRD_PARTY_NOTICES.md)。