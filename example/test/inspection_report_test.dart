import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo_example/presentation/models/drill_task.dart';
import 'package:ultralytics_yolo_example/presentation/screens/inspection_report.dart';

void main() {
  DrillTask sample() =>
      DrillTask(id: 'internal-id', drillBitNumber: 'B-17', bladeCount: 3);

  test('separates missing photos from pending selections', () {
    final task = sample();
    final photo = CapturedPhoto(imageBytes: Uint8List(3));
    task.blades[1].photos.add(photo);
    task.blades[2].photos.add(photo);
    task.blades[2].selectedTeeth.add(
      SelectedTooth(toothNumber: 1, photoIndex: 0, detectionIndex: 0),
    );
    final text = inspectionSummary(task);
    expect(text, contains('3 个刀翼 · 2 张照片 · 已选 1 齿'));
    expect(text, contains('待拍照刀翼　1\n'));
    expect(text, contains('待选齿刀翼　2\n'));
    expect(text, isNot(contains('internal-id')));
    expect(text, isNot(contains('所有刀翼')));
  });

  test('recalculates the summary after editing a task', () {
    final task = sample();
    expect(inspectionSummary(task), contains('待拍照刀翼　1、2、3'));
    for (final blade in task.blades) {
      blade.photos.add(CapturedPhoto(imageBytes: Uint8List(0)));
      blade.selectedTeeth.add(
        SelectedTooth(toothNumber: 1, photoIndex: 0, detectionIndex: 0),
      );
    }
    expect(inspectionSummary(task), contains('所有刀翼均已拍照并选齿'));
    expect(inspectionSummary(task), isNot(contains('待选齿')));
  });

  testWidgets('copies only after an explicit tap', (tester) async {
    final task = sample();
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => InspectionReport(task: task),
              ),
              child: const Text('摘要'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('摘要'));
    await tester.pumpAndSettle();
    expect(copied, isNull);
    await tester.tap(find.text('复制文字摘要'));
    await tester.pumpAndSettle();
    expect(copied, inspectionSummary(task));
  });
}
