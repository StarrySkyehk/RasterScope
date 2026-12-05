# RasterScope

专为 **iOS 27** 打造的**零插值 / 纯正最近邻 (Nearest-Neighbor)** 像素级图片查看工具。

系统自带相册与常见第三方看图软件在缩放图片时，默认采用双线性 / 双三次等平滑重采样与抗锯齿过滤，导致像素画、截图细节、UI 设计稿或低分辨率图片在放大后发虚发糊。**RasterScope** 直接通过自定义 Metal 着色器读取整数坐标下的原始像素 (`colorTexture.read(uint2(x, y))`)，在任意放大倍率下均直接复制最近像素、绝不混合相邻颜色。

## 核心功能

- **纯正无插值 Metal 渲染管线**：
  - 默认「无插值 (Nearest)」模式直接读取源纹理整数像素，支持最高 `128×` 物理屏幕像素放大。
  - 支持「分屏对比 (Split Compare)」：可拖动中间分割线，左侧实时呈现无插值锐利像素，右侧呈现系统常规线性插值效果。
  - 支持「线性对比 (Linear)」全屏切换对照。
- **物理像素级精确缩放与对齐**：
  - 支持 `适应`、`1:1`、`2×`、`4×`、`8×`、`16×`、`32×` 快捷倍率与双指捏合、双击局部放大。
  - 可开启 **整数倍对齐 (`整数倍`)**，将缩放倍率与平移坐标锁定到屏幕物理像素整数倍，确保每个图像像素严格呈现为边长一致的锐利正方形。
- **像素网格、取色器与背景切换**：
  - 放大至 `6×` 及以上时自动显示 1 物理像素宽度的精确像素网格（可一键开关）。
  - 内置十字准星取色器，实时读取中心像素坐标 `(X, Y)`、HEX 与 RGBA 色值并一键复制。
  - 支持暗房灰、透明棋盘格、纯黑、纯白 4 种画布背景切换，方便检查透明通道边缘。
- **多种导入方式与动画帧支持**：
  - 支持授权直连系统相册按相簿浏览原图、`PhotosPicker` 挑选、“文件”App 导入、剪贴板粘贴及内置 3 套像素校准测试卡。
  - 完整支持 8 种 EXIF 方向无损像素坐标转置，以及 GIF / APNG / WebP 多帧动画播放与逐帧步进。
- **无插值整数倍 PNG 导出**：
  - 可将全图或当前可视区域按 `2× / 4× / 8× / 16×` 纯像素复制放大，导出为无损 PNG 并保存到相册或分享。

## 项目结构

```text
RasterScope/
├── App/                 # 应用入口与 URL 打开支持
├── Models/              # 像素帧模型、采样模式、视口物理像素数学计算
├── Services/            # ImageIO 原图解码、8 方向无损转置、无插值放大导出、测试卡与相册管理
├── Rendering/           # PixelShader.metal 与 MetalPixelCanvasView (MTKView)
├── Views/               # 相册主页、全屏查看器、像素信息面板、放大导出面板
└── Resources/           # Info.plist 与 Assets.xcassets（含 1024×1024 像素风图标）
RasterScopeTests/        # 单元测试（视口缩放不动点、EXIF 8 方向像素映射、无混色放大与 PNG 往返）
project.yml              # XcodeGen 工程配置
.github/workflows/       # macOS / Xcode 27 自动化测试与 IPA 打包流水线
```

## GitHub Actions 云端编译 IPA

每次推送到 `main` 分支或手动触发 `Build iOS 27 IPA` 工作流时，GitHub Actions 会在 `xcode-27` 环境中自动执行：
1. `xcodegen generate` 生成 `RasterScope.xcodeproj`；
2. 在 iOS Simulator 上运行 `RasterScopeTests` 单元测试；
3. 编译 Release 无签名真机应用，读取 `Info.plist` 中的版本号并打包为 `RasterScope-v<版本号>-iOS27-unsigned.ipa`；
4. 上传为 Workflow Artifact，并以版本号创建独立 GitHub Release（`v<版本号>`，保留全部历史版本不删除）。

## 自签名安装到 iPhone (iOS 27)

请从本仓库 **Releases**（按版本号如 `v1.0.1`）或 **Actions Artifacts** 下载对应版本的 `RasterScope-v<版本号>-iOS27-unsigned.ipa`，使用以下任意工具配合您的 Apple ID 重签名安装到手机：
- **AltStore / SideStore**
- **Sideloadly**
- **TrollStore**（若设备支持）
- 或本地使用 Xcode 重新签名安装。
