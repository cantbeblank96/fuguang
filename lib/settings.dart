import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

class FollowSettings {
  const FollowSettings({
    this.hz = 30,
    this.ai = false,
    this.zoom = 60,
    this.preview = 15,
    this.sensitivity = 3.8,
    this.response = 70,
    this.stability = 60,
  });
  final bool ai;
  final int hz, preview, response, stability, zoom;
  final double sensitivity;
  static FollowSettings current = const FollowSettings();
  static const rates = [15, 20, 24, 30, 45, 60];

  Map<String, num> toJson() => {
    'ai': ai ? 1 : 0,
    'zoom': zoom,
    'hz': hz,
    'preview': preview,
    'sensitivity': sensitivity,
    'response': response,
    'stability': stability,
  };

  factory FollowSettings.fromJson(Map<String, dynamic> data) {
    const defaults = FollowSettings();
    num read(String key, num fallback, num min, num max) {
      final x = data[key];
      return x is num && x.isFinite ? x.clamp(min, max) : fallback;
    }

    return FollowSettings(
      ai: data['ai'] == 1,
      zoom: read('zoom', defaults.zoom, 0, 100).round(),
      hz: rates.contains(data['hz'])
          ? (data['hz'] as num).toInt()
          : defaults.hz,
      preview: read('preview', defaults.preview, 5, 30).round(),
      sensitivity: read('sensitivity', defaults.sensitivity, 1, 7).toDouble(),
      response: read('response', defaults.response, 0, 100).round(),
      stability: read('stability', defaults.stability, 0, 100).round(),
    );
  }

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/follow.json');
  }

  static Future<void> load() async {
    try {
      final data = jsonDecode(await (await _file()).readAsString());
      if (data is Map<String, dynamic>) current = FollowSettings.fromJson(data);
    } on Exception {
      // First launch or a damaged settings file. Use safe defaults.
    }
  }

  Future<void> save() async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(toJson()), flush: true);
    await temp.rename(file.path);
  }

  // Time-adjusted exponential smoothing. Small excursions are likely noise,
  // while deliberate movements should converge within a few display frames.
  double blend(double distance, int micros) {
    final slow = .37 - .0031 * stability;
    final fast = .47 + .0048 * response;
    final t = ((distance - .002) / .036).clamp(0.0, 1.0);
    final fraction = slow + (fast - slow) * t * t * (3 - 2 * t);
    return 1 -
        math.pow(1 - fraction, micros.clamp(1000, 66667) * 60 / 1e6).toDouble();
  }
}

Future<bool> advancedSettings(BuildContext context) async {
  final result = await showDialog<FollowSettings>(
    context: context,
    builder: (_) => const _SettingsDialog(),
  );
  if (result == null) return false;
  FollowSettings.current = result;
  try {
    await result.save();
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('设置已生效，未能保存到本机')));
    }
  }
  return true;
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog();
  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  var draft = FollowSettings.current.toJson();

  Widget _control(
    String key,
    String name,
    String hint,
    double min,
    double max,
    int steps, {
    String unit = '',
  }) {
    const rates = FollowSettings.rates;
    final rate = key == 'hz';
    final value = draft[key]!;
    final label = key == 'sensitivity'
        ? value.toStringAsFixed(1)
        : value.round().toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '$label$unit',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        Text(hint, style: Theme.of(context).textTheme.bodySmall),
        Slider(
          value: rate
              ? rates.indexOf(value.toInt()).toDouble()
              : value.toDouble(),
          min: min,
          max: max,
          divisions: steps,
          semanticFormatterCallback: (v) => rate
              ? '${rates[v.round()]} 帧每秒'
              : '${v.toStringAsFixed(key == 'sensitivity' ? 1 : 0)}$unit',
          onChanged: (v) =>
              setState(() => draft[key] = rate ? rates[v.round()] : v),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    title: Row(
      children: [
        const Expanded(
          child: Text(
            '高级设置',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(
          onPressed: () =>
              setState(() => draft = const FollowSettings().toJson()),
          child: const Text('恢复默认'),
        ),
      ],
    ),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _control(
              'hz',
              '跟随帧率上限',
              '实际帧率取决于相机和设备性能，调低可省电。',
              0,
              (FollowSettings.rates.length - 1).toDouble(),
              FollowSettings.rates.length - 1,
              unit: ' 帧/秒',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'AI 背景补全',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                draft['ai'] == 1
                    ? '首次生成人像背景需下载约 28 MB 模型。照片留在本机，之后可离线使用。'
                    : '轻量视差无需下载。开启 AI 后，首次使用需下载约 28 MB 模型。',
              ),
              value: draft['ai'] == 1,
              onChanged: (on) => setState(() => draft['ai'] = on ? 1 : 0),
            ),
            const SizedBox(height: 12),
            _control(
              'zoom',
              '远近缩放',
              '靠近时放大，后退时缩小。调至 0 可关闭。',
              0,
              100,
              20,
              unit: '%',
            ),
            _control(
              'sensitivity',
              '移动灵敏度',
              '相同的头部移动能带动画面移动多远。',
              1,
              7,
              30,
              unit: '×',
            ),
            _control(
              'response',
              '移动响应',
              '调高后，转头时画面能更快跟上。',
              0,
              100,
              20,
              unit: '%',
            ),
            _control(
              'stability',
              '静止防抖',
              '调高后，细小晃动对画面的影响更小。',
              0,
              100,
              20,
              unit: '%',
            ),
            if (Platform.isWindows)
              _control(
                'preview',
                '观察窗帧率上限',
                '只影响预览画面，最高不超过跟随帧率。',
                5,
                30,
                5,
                unit: ' 帧/秒',
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, FollowSettings.fromJson(draft)),
        child: const Text('应用'),
      ),
    ],
  );
}
