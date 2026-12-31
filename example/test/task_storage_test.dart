import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';
import 'package:ultralytics_yolo_example/presentation/models/drill_task.dart';
import 'package:ultralytics_yolo_example/presentation/screens/inspection_report.dart';
import 'package:ultralytics_yolo_example/presentation/services/task_storage.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory documents;
  late File metadata;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('drill-test-');
    metadata = File('${documents.path}/drill_tasks/tasks.json');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return documents.path;
      }
      throw MissingPluginException();
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await documents.delete(recursive: true);
  });

  Future<void> seed() async {
    final task = DrillTask(id: '123', drillBitNumber: 'A-7', bladeCount: 2);
    for (var i = 0; i < 3; i++) {
      final blade = task.blades.first;
      blade.photos.add(
        CapturedPhoto(
          imageBytes: Uint8List.fromList([i + 1]),
          detections: [
            YOLOResult.fromMap({'className': 'target-$i'}),
          ],
        ),
      );
      blade.selectedTeeth.add(
        SelectedTooth(toothNumber: i + 1, photoIndex: i, detectionIndex: 0),
      );
    }
    await TaskStorage.saveAll([task]);
  }

  test('missing first and middle photo cannot steal a selection', () async {
    await seed();
    final data = jsonDecode(await metadata.readAsString()) as List;
    final photos = data.first['blades'].first['photos'] as List;
    await File(photos[0]['path'] as String).delete();
    await File(photos[1]['path'] as String).delete();

    final task = (await TaskStorage.loadAll()).single;
    final blade = task.blades.first;
    expect(blade.photos.single.imageBytes, [3]);
    expect(blade.photos.single.detections.single.className, 'target-2');
    expect(blade.selectedTeeth, hasLength(1));
    expect(blade.selectedTeeth.single.photoIndex, 0);
    expect(blade.selectedTeeth.single.toothNumber, 1);
    expect(inspectionSummary(task), contains('待拍照刀翼　2'));
    expect(inspectionSummary(task), contains('已选 1 齿'));
    await TaskStorage.saveAll([task]);
    final restored = (await TaskStorage.loadAll()).single;
    expect(restored.blades.first.photos.single.imageBytes, [3]);
    expect(restored.totalTeethCount, 1);
  });

  test('skips invalid boxes, stale links and duplicate selections', () async {
    await seed();
    final data = jsonDecode(await metadata.readAsString()) as List;
    final blade = data.first['blades'].first;
    final detections = blade['photos'][1]['detections'] as List;
    detections.insertAll(0, [
      null,
      {'boundingBox': 'broken'},
    ]);
    final teeth = blade['selectedTeeth'] as List;
    teeth[1]['detectionIndex'] = 2;
    teeth.addAll([
      teeth[1],
      {'toothNumber': 5, 'photoIndex': -1, 'detectionIndex': 0},
      {'toothNumber': 6, 'photoIndex': 1, 'detectionIndex': 0},
      {'toothNumber': 7, 'photoIndex': 1, 'detectionIndex': 99},
      {'toothNumber': 8, 'photoIndex': 'bad', 'detectionIndex': 0},
    ]);
    await metadata.writeAsString(jsonEncode(data));

    final restored = (await TaskStorage.loadAll()).single.blades.first;
    expect(restored.photos[1].detections.single.className, 'target-1');
    expect(restored.selectedTeeth.map((t) => t.toothNumber), [1, 2, 3]);
    expect(restored.selectedTeeth.map((t) => t.photoIndex), [0, 1, 2]);
    expect(restored.selectedTeeth[1].detectionIndex, 0);
  });

  test('restores app-owned files after the documents path changes', () async {
    await seed();
    final data = jsonDecode(await metadata.readAsString()) as List;
    final photos = data.first['blades'].first['photos'] as List;
    photos[0]['path'] = '/old/Documents/drill_tasks/123/photo_1_0.jpg';
    final otherFile = File('${documents.path}/outside.jpg');
    await otherFile.writeAsBytes([42]);
    photos[1]['path'] = otherFile.path;
    photos[2]['path'] = null;
    await metadata.writeAsString(jsonEncode(data));

    final restored = (await TaskStorage.loadAll()).single.blades.first;
    expect(restored.photos.single.imageBytes, [1]);
    expect(restored.selectedTeeth.single.toothNumber, 1);
  });

  test('missing all photos leaves the blade ready for recapture', () async {
    await seed();
    final data = jsonDecode(await metadata.readAsString()) as List;
    final photos = data.first['blades'].first['photos'] as List;
    for (final photo in photos) {
      await File(photo['path'] as String).delete();
    }
    final restored = (await TaskStorage.loadAll()).single;
    expect(restored.completedBladeCount, 0);
    expect(restored.totalTeethCount, 0);
    expect(inspectionSummary(restored), contains('待拍照刀翼　1、2'));
  });

  test(
    'interleaved saves preserve later photos and do not rewrite originals',
    () async {
      await seed();
      final task = (await TaskStorage.loadAll()).single;
      final before = jsonDecode(await metadata.readAsString()) as List;
      final firstPath =
          before.first['blades'].first['photos'][0]['path'] as String;
      final first = File(firstPath);
      final oldTime = DateTime.utc(2020, 1, 1);
      await first.setLastModified(oldTime);
      final pending = TaskStorage.saveAll([task]);
      task.blades.last.photos.add(
        CapturedPhoto(imageBytes: Uint8List.fromList([7])),
      );
      await Future.wait([
        pending,
        TaskStorage.saveAll([task]),
      ]);
      final saved = (await TaskStorage.loadAll()).single;
      expect(saved.blades.last.photos.single.imageBytes, [7]);
      expect((await first.lastModified()).toUtc(), oldTime);
      expect(saved.totalTeethCount, 3);
    },
  );

  test('failed save preserves existing metadata and allows retry', () async {
    await seed();
    final original = await metadata.readAsString();
    final invalid = DrillTask(
      id: '../outside',
      drillBitNumber: 'X',
      bladeCount: 1,
    );
    await expectLater(TaskStorage.saveAll([invalid]), throwsFormatException);
    expect(await metadata.readAsString(), original);
    final task = (await TaskStorage.loadAll()).single;
    task.drillBitNumber = 'recovered';
    await TaskStorage.saveAll([task]);
    expect((await TaskStorage.loadAll()).single.drillBitNumber, 'recovered');
  });

  test(
    'broken metadata cannot silently look like an empty task list',
    () async {
      await seed();
      await metadata.writeAsString('[{"id":');
      await expectLater(TaskStorage.loadAll(), throwsFormatException);
      expect(await metadata.readAsString(), '[{"id":');
    },
  );
}
