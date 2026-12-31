import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo_example/presentation/models/drill_task.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';
import 'package:ultralytics_yolo_example/presentation/screens/blade_capture_screen.dart';
import 'package:ultralytics_yolo_example/presentation/screens/drill_home_screen.dart';
import 'package:ultralytics_yolo_example/presentation/screens/inspection_report.dart';
import 'package:ultralytics_yolo_example/presentation/screens/task_detail_screen.dart';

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
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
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

  testWidgets('search and pending filter open the matching task', (
    tester,
  ) async {
    final finished = DrillTask(id: '1', drillBitNumber: 'A-1', bladeCount: 1);
    finished.blades.first.photos.add(CapturedPhoto(imageBytes: Uint8List(1)));
    finished.blades.first.selectedTeeth.add(
      SelectedTooth(toothNumber: 1, photoIndex: 0, detectionIndex: 0),
    );
    final pending = sample();
    var saves = 0;
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: DrillHomeScreen(
          loadTasks: () async => [finished, pending],
          saveTasks: (_) async {
            saves++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('钻头编号: A-1'), findsOneWidget);
    await tester.tap(find.text('未完成'));
    await tester.pumpAndSettle();
    expect(find.text('钻头编号: A-1'), findsNothing);
    await tester.enterText(find.byType(TextField), ' b-17 ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('钻头编号: B-17'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TaskDetailScreen>(find.byType(TaskDetailScreen)).task,
      same(pending),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(saves, 1);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    await tester.tap(find.text('没有匹配任务，清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('钻头编号: A-1'), findsOneWidget);
    expect(find.text('钻头编号: B-17'), findsOneWidget);
  });

  testWidgets('a failed read blocks writes until retry succeeds', (
    tester,
  ) async {
    var attempts = 0;
    var saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DrillHomeScreen(
          loadTasks: () async {
            if (++attempts == 1) throw const FormatException();
            return [sample()];
          },
          saveTasks: (_) async {
            saves++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新建任务'), findsNothing);
    await tester.tap(find.text('无法读取任务，点此重试'));
    await tester.pumpAndSettle();
    expect(find.text('钻头编号: B-17'), findsOneWidget);
    expect(saves, 0);
  });

  testWidgets('opens only the missing blade and can leave while loading', (
    tester,
  ) async {
    final task = sample();
    task.blades.first.photos.add(CapturedPhoto(imageBytes: Uint8List(1)));
    var saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TaskDetailScreen(
          task: task,
          onSave: () async {
            saves++;
          },
        ),
      ),
    );
    await tester.tap(find.byTooltip('检测摘要'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('补拍 · 刀翼 2'));
    await tester.tap(find.text('补拍 · 刀翼 2'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final camera = tester.widget<BladeCaptureScreen>(
      find.byType(BladeCaptureScreen),
    );
    expect(camera.task, same(task));
    expect(camera.singleBlade, isTrue);
    expect(camera.bladeIndex, 1);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailScreen), findsOneWidget);
    expect(saves, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('offers selection only when detections exist', (tester) async {
    final task = DrillTask(id: 'one', drillBitNumber: 'One', bladeCount: 1);
    task.blades.first.photos.add(CapturedPhoto(imageBytes: Uint8List(1)));
    Widget report() => MaterialApp(
      home: Scaffold(body: InspectionReport(task: task, allowResume: true)),
    );
    await tester.pumpWidget(report());
    expect(find.text('补拍 · 刀翼 1'), findsOneWidget);
    task.blades.first.photos.first.detections = [
      YOLOResult.fromMap({'className': 'target'}),
    ];
    await tester.pumpWidget(report());
    expect(find.text('选齿 · 刀翼 1'), findsOneWidget);
    task.blades.first.selectedTeeth.add(
      SelectedTooth(toothNumber: 1, photoIndex: 0, detectionIndex: 0),
    );
    await tester.pumpWidget(report());
    expect(find.text('选齿 · 刀翼 1'), findsNothing);
    expect(find.text('补拍 · 刀翼 1'), findsNothing);
  });
}
