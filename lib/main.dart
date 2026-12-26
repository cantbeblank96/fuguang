import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'settings.dart';

import 'album.dart';
import 'desktop_vision.dart';
import 'scene.dart';
import 'viewer.dart';

const ink = Color(0xff143d3b);
const paper = Color(0xfff7f6ef);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  await FollowSettings.load();
  runApp(const Fuguang());
}

class Fuguang extends StatelessWidget {
  const Fuguang({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '浮光相册',
    theme: ThemeData(
      scaffoldBackgroundColor: paper,
      colorScheme: ColorScheme.fromSeed(
        seedColor: ink,
        primary: ink,
        surface: paper,
      ),
    ),
    home: const AlbumScreen(),
  );
}

class AlbumScreen extends StatefulWidget {
  const AlbumScreen({super.key});
  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  final picker = ImagePicker();
  List<Photo> photos = [];
  String? busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _load() async {
    try {
      final data = await loadPhotos();
      if (!mounted) return;
      setState(() => photos = data);
      if (Platform.isAndroid) {
        final lost = await picker.retrieveLostData();
        if (mounted && lost.files?.isNotEmpty == true) {
          await _import(lost.files!.first);
        }
      }
    } catch (e) {
      _message('未能读取相册，请检查本机存储空间。');
    }
  }

  Future<void> _pick(ImageSource source) async {
    if (busy != null) return;
    try {
      if (Platform.isWindows && source == ImageSource.camera) {
        final bytes = await showDialog<Uint8List>(
          context: context,
          builder: (_) => const DesktopCapture(),
        );
        if (mounted && bytes != null) {
          await _import(null, cameraBytes: bytes);
        }
        return;
      }
      setState(() => busy = '正在打开…');
      final file = await picker.pickImage(
        source: source,
        maxWidth: 2200,
        maxHeight: 2200,
        requestFullMetadata: false,
      );
      if (mounted && file != null) await _import(file);
    } catch (e) {
      _message('无法打开相机或照片，请检查系统权限。');
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> _import(XFile? file, {Uint8List? cameraBytes}) async {
    setState(() => busy = '正在生成景深…');
    try {
      final photo = await addPhoto(
        file == null ? null : File(file.path),
        cameraBytes: cameraBytes,
      );
      if (!mounted) return;
      setState(() {
        photos.insert(0, photo);
        busy = null;
      });
      await _open(photo);
    } catch (e) {
      _message('处理失败，请检查存储空间或尝试另一张照片。');
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> _open([Photo? photo]) async {
    final remove = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => Viewer(photo: photo)));
    if (remove == true && photo != null) {
      try {
        await photo.dir.delete(recursive: true);
        await FileImage(photo.source).evict();
        if (mounted) setState(() => photos.remove(photo));
      } catch (e) {
        _message('未能删除这张照片。');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: Stack(
            children: [
              CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.layers_rounded,
                            color: ink,
                            size: 34,
                          ),
                          const SizedBox(width: 9),
                          const Text(
                            '浮光相册',
                            style: TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                              color: ink,
                              letterSpacing: 2,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: '高级设置',
                            icon: const Icon(Icons.tune_rounded),
                            onPressed: () => advancedSettings(context),
                          ),
                          IconButton(
                            tooltip: '使用说明',
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('让照片跟着你动'),
                                content: const Text(
                                  '拍照或从相册选择，人像会自动分层，其他照片会模拟远近景深。\n\n打开照片，拖动预览，或点「开启跟随」后正对摄像头，保持设备不动，缓慢左右移动头部。可点准星重新居中。点右上角「观察窗」查看人脸框和视点，窗口可以并列显示、悬浮或收起。收起不会关闭跟随。\n\n处理在本机完成。跟随画面不会保存，退出预览或最小化窗口即关闭相机。',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context),
                                    child: const Text('知道了'),
                                  ),
                                ],
                              ),
                            ),
                            icon: const Icon(
                              Icons.help_outline_rounded,
                              color: ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    sliver: SliverToBoxAdapter(
                      child: GestureDetector(
                        onTap: () => _open(),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: AspectRatio(
                            aspectRatio: Platform.isWindows ? 1.85 : 1.15,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(painter: Lake()),
                                ),
                                const DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.center,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Color(0xdd092e36),
                                      ],
                                    ),
                                  ),
                                ),
                                const Positioned(
                                  left: 18,
                                  top: 18,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Color(0xcdfffbf0),
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(24),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 6,
                                        horizontal: 12,
                                      ),
                                      child: Text(
                                        '视差示例',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const Positioned(
                                  left: 21,
                                  right: 20,
                                  bottom: 20,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '湖上日落',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 25,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 2,
                                              ),
                                            ),
                                            SizedBox(height: 4),
                                            Text(
                                              '点击体验立体视差',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 13,
                                                letterSpacing: 1,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      CircleAvatar(
                                        backgroundColor: paper,
                                        foregroundColor: ink,
                                        radius: 22,
                                        child: Icon(
                                          Icons.arrow_outward_rounded,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 54),
                              ),
                              onPressed: () => _pick(ImageSource.gallery),
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                              ),
                              label: const Text('导入照片'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xffdfe9df),
                                foregroundColor: ink,
                                minimumSize: const Size(0, 54),
                              ),
                              onPressed: () => _pick(ImageSource.camera),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('拍照'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          const Text(
                            '我的照片',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 19,
                              color: ink,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${photos.length} 张',
                            style: const TextStyle(color: Color(0xff617776)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (photos.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(20, 24, 20, 40),
                        child: Column(
                          children: [
                            Icon(
                              Icons.photo_library_outlined,
                              size: 35,
                              color: Color(0xff78948c),
                            ),
                            SizedBox(height: 12),
                            Text(
                              '试试一张人物和背景分明的照片',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xff536965)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: .84,
                          ),
                      itemCount: photos.length,
                      itemBuilder: (context, index) {
                        final photo = photos[index];
                        return GestureDetector(
                          onTap: () => _open(photo),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(
                                  photo.source,
                                  cacheWidth: 480,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const Icon(Icons.broken_image_outlined),
                                ),
                                Positioned(
                                  bottom: 10,
                                  left: 10,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                        horizontal: 9,
                                      ),
                                      child: Text(
                                        photo.portrait ? '人像分层' : '场景景深',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              if (busy != null) ...[
                const ModalBarrier(dismissible: false, color: Colors.black45),
                Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(26),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(busy!),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
