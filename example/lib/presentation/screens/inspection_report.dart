import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ultralytics_yolo_example/presentation/models/drill_task.dart';

/// Builds a text snapshot without paths, photos, or raw detection data.
String inspectionSummary(DrillTask task) {
  final rows = <String>[];
  final missing = <int>[];
  final pending = <int>[];
  var photoCount = 0;
  var toothCount = 0;
  for (final blade in task.blades) {
    final id = blade.bladeNumber;
    final photos = blade.photos.length;
    final teeth = blade.selectedTeeth.length;
    photoCount += photos;
    toothCount += teeth;
    if (photos == 0) {
      missing.add(id);
    } else if (teeth == 0) {
      pending.add(id);
    }
    rows.add('刀翼 $id　$photos 张照片 · 已选 $teeth 齿');
  }
  return [
    '钻头 ${task.drillBitNumber} · 采集摘要',
    '${task.blades.length} 个刀翼 · $photoCount 张照片 · 已选 $toothCount 齿',
    if (missing.isNotEmpty) '待拍照刀翼　${missing.join('、')}',
    if (pending.isNotEmpty) '待选齿刀翼　${pending.join('、')}',
    if (rows.isEmpty) '尚无刀翼记录',
    if (rows.isNotEmpty && missing.isEmpty && pending.isEmpty) '所有刀翼均已拍照并选齿',
    '',
    ...rows,
  ].join('\n');
}

class InspectionReport extends StatelessWidget {
  const InspectionReport({
    super.key,
    required this.task,
    this.allowResume = false,
  });

  final bool allowResume;

  final DrillTask task;

  @override
  Widget build(BuildContext context) {
    final summary = inspectionSummary(task);
    final missing = task.blades.indexWhere((b) => b.photos.isEmpty);
    final next = missing >= 0
        ? missing
        : task.blades.indexWhere((b) => b.selectedTeeth.isEmpty);
    final capture =
        next >= 0 &&
        task.blades[next].photos.every((p) => p.detections.isEmpty);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text('检测摘要', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          SelectableText(summary, style: const TextStyle(height: 1.65)),
          const SizedBox(height: 18),
          if (allowResume && next >= 0) ...[
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(next),
              icon: Icon(
                capture ? Icons.add_a_photo_outlined : Icons.touch_app,
              ),
              label: Text(
                '${capture ? '补拍' : '选齿'} · 刀翼 ${task.blades[next].bladeNumber}',
              ),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            icon: const Icon(Icons.copy_outlined),
            label: const Text('复制文字摘要'),
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: summary));
              } on PlatformException {
                if (!context.mounted) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('复制失败，请长按文字手动复制')));
                return;
              }
              if (!context.mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已复制摘要，不含图片')));
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }
}
