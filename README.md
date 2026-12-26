# <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="48" alt="落日归帆"> 浮光相册 · Fuguang

把一张照片变成随视点变化的立体相册。手机或电脑保持不动，你左右移动时，照片里的近景和远景会以不同幅度滑动。靠近摄像头，画面会轻微放大，后退则缩小。

<p align="center">
  <img src="docs/samples.png" alt="浮光相册首页，风景和人像两种视差示例并排显示" width="240">
  &nbsp;&nbsp;
  <img src="docs/mona-lisa.png" alt="蒙娜丽莎人像视差示例、观察窗入口和景深滑杆" width="240">
</p>

<p align="center"><em>Flutter 窄屏预览。两张示例均可离线体验，无需照片或相机权限。</em></p>

## 试一试

1. 打开「湖上日落」或「蒙娜丽莎」，拖动画面或移动鼠标。在肖像示例中，可以观察人物相对于石桥、山脊和落日的移动。人物是根据达·芬奇原作重新绘制的独立插画图层，背景由程序绘制，无需下载 AI 补全模型。
2. 点「开启跟随」，正对前置摄像头，保持片刻。等双眼中心校准后再移动头部。点准星可重新设定中心和距离。
3. 打开「观察窗」，对照镜像画面、人脸框、双眼和校准原点。可并排查看、切换成悬浮小窗或收起。收起后跟随仍然工作。
4. 拍摄或导入一张人物与背景分明的单人照。调节景深，在「高级设置」里切换 AI 背景补全、跟随帧率、远近缩放、灵敏度和防抖。

## 工作原理

- **分层**　移动端使用 ML Kit，Windows 使用 MediaPipe。程序清理人像轮廓并计算与轮廓的距离。普通场景根据画面高度近似远近关系。
- **补全**　默认使用轻量视差，在轮廓附近拉伸背景。可选的 MI-GAN 会推测人物背后的内容，并将结果按照片缓存。细发和直线附近仍可能有接缝。
- **跟随**　双眼中点控制视点，双眼间距的相对变化控制缩放。闭眼时暂停，出画后重新居中会自动校准。一次只跟随一人。
- **绘制**　Flutter 通过[片元着色器](shaders/parallax.frag)合成不同深度的画面。单张照片只能模拟有限视角，不能还原被遮挡的真实场景。

## 数据与模型

照片在设备上处理。导入后保存长边不超过 1600 像素的 JPEG 副本，删除相册内照片只会移除该副本及其缓存。跟随画面不会保存，不向模型下载站点发送照片或摄像头画面。

首次需要 AI 补全时才下载 MI-GAN v2，约 28.1 MB。当前主分支优先从 [GitHub Releases](https://github.com/cantbeblank96/fuguang/releases/tag/migan-v2) 获取，网络中断或文件校验失败时自动改从 [Hugging Face 上游](https://huggingface.co/andraniksargsyan/migan) 重新下载。下载期间可继续查看轻量画面，两处均失败时可手动重试。已缓存的模型可离线复用。

两个来源使用同一份[模型文件](https://github.com/cantbeblank96/fuguang/releases/download/migan-v2/migan_pipeline_v2.onnx)。应用在使用前会核对长度和 SHA-256。需要自托管时，可在 `flutter run` 或 `flutter build apk` 时添加 `--dart-define=FUGUANG_MODEL_URL=https://example.org/migan_pipeline_v2.onnx` 并替换网址。指定自托管地址后仅访问该来源，校验规则保持不变。

```text
SHA-256  6f1f3530a1a2324b19752018ce756088b07973cda8d7d890034ace5c8a48c40b
```

## 从源码运行

本项目使用 Flutter 3.50.3。以下命令从仓库根目录执行。

```sh
git clone https://github.com/cantbeblank96/fuguang.git
cd fuguang
flutter pub get
```

### Android

使用 Android SDK 36 和完整 JDK 21，Java 编译目标为 17，最低 Android API 24。若 Flutter 使用其他 JDK，先用 `flutter doctor -v` 确认 Java 路径。当前 Android Lint 在 JDK 17 下检查插件时可能报 `List.removeLast()` 错误。

```sh
flutter devices
flutter run
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64,android-x64
```

从 `build/app/outputs/flutter-apk/` 选装一个 APK。大多数手机使用 `arm64-v8a`，较老的 32 位设备使用 `armeabi-v7a`，部分模拟器使用 `x86_64`。当前 Release 配置使用调试证书，适合本地测试。正式发布前请配置独立的签名密钥。

### Windows x64

需要 PowerShell 7、Flutter、Visual Studio 的 MSVC x64 C++ 工具链、Windows SDK、Python 和 pip。当前脚本使用 VC145 运行库，首次构建会下载嵌入式 Python 3.12、视觉依赖和跟随、分割模型。

```powershell
./desktop/build.ps1
./build/windows/x64/runner/Release/fuguang.exe
```

脚本同时输出 `build/packages/fuguang-windows-x64.zip`。复制到其他电脑时请解压整个目录。依赖已准备好时可传入 `-SkipPubGet`，仅重新打包现有版本时使用 `-PackageOnly`。

### iOS

需要 macOS、Xcode、Python 3 和签名配置。工程使用 Swift Package Manager。准备脚本会下载并校验 [ML Kit 9.0.3 的三个资源包](https://github.com/d-date/google-mlkit-swiftpm/releases/tag/9.0.3)，放到 `ios/mlkit_bundles/`。在 Xcode 中为 Runner 选择开发团队后运行。

```sh
python3 ios/prepare_mlkit.py
open ios/Runner.xcworkspace
```

已在 Windows 验证视觉组件。荣耀 NEW-AN90（Android 12，arm64）上的 Release 包已实测两张内置示例、拖动视差、自动回中和观察窗切换。前置摄像头跟随已验证自动校准、闭眼暂停、恢复跟随和距离缩放。iOS 构建和真机测试尚未完成。

## 测试与性能

```sh
flutter analyze
flutter test
```

在 Windows 上还可用打包后的解释器执行 `./build/windows/x64/runner/Release/vision/python.exe -B desktop/test_vision.py`。测试覆盖双眼校准、远近缩放、轮廓处理、观察窗、设置以及模型下载和缓存。

<details>
<summary>0.1.0 基线包体实测</summary>

| 文件 | 优化前 | 优化后 | 降幅 |
| --- | ---: | ---: | ---: |
| Android arm64-v8a | 241.8 MB | 60.9 MB | 74.8% |
| Android armeabi-v7a | 241.8 MB | 46.6 MB | 80.7% |
| Android x86_64 | 241.8 MB | 68.3 MB | 71.8% |
| Windows x64 ZIP | 162.5 MB | 96.5 MB | 40.6% |
| Windows x64 解压后 | 382.5 MB | 247.7 MB | 35.2% |

1 MB = 1,000,000 字节。Android 以原 Debug APK 为基准，包含切换 Release、按架构拆分和移出模型的综合效果。Windows 两次使用相同 ZIP 压缩参数。新包不含按需下载的模型和相册数据。

</details>

技术记录包括[跟随性能与资源开销](notes/跟随性能与资源开销.md)、[人像轮廓与背景遮挡](notes/人像轮廓与背景遮挡.md)和 [AI 背景补全对比](notes/AI背景补全对比.md)。

## 参与和许可

欢迎提交 Issue 或 Pull Request。反馈问题时请注明平台、系统版本、复现步骤和跟随设置，避免附上私人照片、相机原始帧或签名文件。

本项目原创代码采用 [GNU GPL v3.0](LICENSE)（`GPL-3.0-only`）。第三方组件和模型保留各自许可。[MI-GAN](https://github.com/Picsart-AI-Research/MI-GAN) 的 [MIT 许可及版权声明](assets/models/MI-GAN-LICENSE)随应用提供。
