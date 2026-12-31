import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';
import 'package:ultralytics_yolo_example/presentation/models/drill_task.dart';

/// 任务数据持久化管理器。
///
/// 存储策略：
/// - 任务元数据（钻头编号、刀翼数、刀齿选择）→ JSON 文件
/// - 照片原始字节 → 独立 JPEG 文件
///
/// 目录结构：
/// ```
/// <appDocs>/drill_tasks/
///   tasks.json
///   <taskId>/photo_<blade>_<index>.jpg
/// ```
class TaskStorage {
  TaskStorage._();
  static const _dirName = 'drill_tasks';
  static const _metaFile = 'tasks.json';

  static Future<String> _rootPath() async {
    final appDir = await getApplicationDocumentsDirectory();
    return '${appDir.path}/$_dirName';
  }

  // ── 保存 ────────────────────────────────────────────────

  // 采集与返回页面都可能触发保存，串行提交以防止旧快照覆盖新快照。
  static Future<void> _pending = Future<void>.value();
  static final _photoPaths = Expando<String>();
  static final _safeId = RegExp(r'^[a-zA-Z0-9_-]+$');

  static Future<void> saveAll(List<DrillTask> tasks) {
    final snapshot = List<DrillTask>.of(tasks);
    final save = _pending.then((_) => _writeAll(snapshot));
    // 调用方仍能收到错误，下一次重试不因上一次失败被跳过。
    _pending = save.catchError((Object _) {});
    return save;
  }

  static Future<void> _writeAll(List<DrillTask> tasks) async {
    final root = await _rootPath();
    final jsonList = <Map<String, dynamic>>[];
    for (final task in tasks) {
      if (!_safeId.hasMatch(task.id)) throw const FormatException('无效的任务编号');
      jsonList.add(await _taskToJson(task, root));
    }

    final metaPath = '$root/$_metaFile';
    final staging = File('$metaPath.tmp');
    await staging.create(recursive: true);
    await staging.writeAsString(jsonEncode(jsonList), flush: true);
    await staging.rename(metaPath);
  }

  // 已保存的原图保持原文件名。丢图后照片列表会缩短，不能按新下标覆盖原图。
  static Future<String> _savePhoto(
    String taskDir,
    int blade,
    int index,
    CapturedPhoto photo,
  ) async {
    final prefix = '$taskDir/photo_${blade}_';
    final saved = _photoPaths[photo];
    if (saved != null &&
        saved.startsWith(prefix) &&
        await File(saved).exists()) {
      return saved;
    }
    var file = File('$prefix$index.jpg');
    while (await file.exists()) {
      index++;
      file = File('$prefix$index.jpg');
    }
    await file.create(recursive: true);
    await file.writeAsBytes(photo.imageBytes, flush: true);
    _photoPaths[photo] = file.path;
    return file.path;
  }

  static Future<Map<String, dynamic>> _taskToJson(
    DrillTask task,
    String root,
  ) async {
    final taskDir = '$root/${task.id}';

    final bladesJson = <Map<String, dynamic>>[];
    for (final blade in task.blades) {
      final photosJson = <Map<String, dynamic>>[];

      for (var pi = 0; pi < blade.photos.length; pi++) {
        final photo = blade.photos[pi];
        final photoPath = await _savePhoto(
          taskDir,
          blade.bladeNumber,
          pi,
          photo,
        );
        photosJson.add({
          'path': photoPath,
          'detections': photo.detections.map((d) => d.toMap()).toList(),
        });
      }

      bladesJson.add({
        'bladeNumber': blade.bladeNumber,
        'photos': photosJson,
        'selectedTeeth': blade.selectedTeeth
            .map(
              (t) => {
                'toothNumber': t.toothNumber,
                'photoIndex': t.photoIndex,
                'detectionIndex': t.detectionIndex,
              },
            )
            .toList(),
      });
    }

    return {
      'id': task.id,
      'drillBitNumber': task.drillBitNumber,
      'bladeCount': task.bladeCount,
      'createdAt': task.createdAt.toIso8601String(),
      'blades': bladesJson,
    };
  }

  // ── 加载 ────────────────────────────────────────────────

  /// 加载所有任务（含照片文件读取）。
  static Future<List<DrillTask>> loadAll() async {
    final root = await _rootPath();
    final metaPath = '$root/$_metaFile';
    final metaFile = File(metaPath);

    if (!await metaFile.exists()) return [];

    final data = jsonDecode(await metaFile.readAsString());
    if (data is! List) throw const FormatException('任务列表格式无效');
    final tasks = <DrillTask>[];
    for (final item in data) {
      if (item is! Map<String, dynamic>) throw const FormatException('任务格式无效');
      tasks.add(await _taskFromJson(item, root));
    }
    return tasks;
  }

  static Future<DrillTask> _taskFromJson(
    Map<String, dynamic> json,
    String root,
  ) async {
    final id = json['id'] as String;
    final count = json['bladeCount'] as int;
    if (!_safeId.hasMatch(id) || count < 1 || count > 20) {
      throw const FormatException('无效的任务编号或刀翼数量');
    }
    final task = DrillTask(
      id: id,
      drillBitNumber: json['drillBitNumber'] as String,
      bladeCount: count,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
    final seen = <int>{};
    for (final blade in (json['blades'] as List? ?? const [])) {
      final number = blade['bladeNumber'] as int;
      if (number < 1 || number > count || !seen.add(number)) {
        throw const FormatException('无效的刀翼编号');
      }
      await _loadBlade(blade, task.blades[number - 1], '$root/$id', id);
    }
    return task;
  }

  static Future<void> _loadBlade(
    Map<String, dynamic> data,
    BladeData blade,
    String taskDir,
    String taskId,
  ) async {
    // 老版本记录的是绝对路径。应用目录变化时，仅在当前任务目录内恢复原文件。
    final filePattern = RegExp(
      '^photo_${blade.bladeNumber}_[0-9]+'
      r'\.jpg$',
    );
    final photos = data['photos'] as List? ?? const [];
    final links = <(int, int), (int, int)>{};
    final seen = <String>{};
    for (var i = 0; i < photos.length; i++) {
      final raw = photos[i];
      if (raw is! Map || raw['path'] is! String) continue;
      final path = (raw['path'] as String).replaceAll('\\', '/');
      final name = path.split('/').last;
      if (!filePattern.hasMatch(name) ||
          !path.endsWith('/$taskId/$name') ||
          !seen.add(name)) {
        continue;
      }
      final file = File('$taskDir/$name');
      try {
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        final detections = <YOLOResult>[];
        final boxes = raw['detections'];
        if (boxes is List) {
          for (var j = 0; j < boxes.length; j++) {
            final box = boxes[j];
            if (box is! Map) continue;
            try {
              final detection = YOLOResult.fromMap(box);
              links[(i, j)] = (blade.photos.length, detections.length);
              detections.add(detection);
            } on TypeError {
              // 单个检测框格式错误时保留同一张照片里的其他检测框。
              continue;
            }
          }
        }
        final photo = CapturedPhoto(imageBytes: bytes, detections: detections);
        _photoPaths[photo] = file.path;
        blade.photos.add(photo);
      } on PathNotFoundException {
        // 文件可能在 exists 和 readAsBytes 之间丢失。
        continue;
      }
    }

    for (final tooth in (data['selectedTeeth'] as List? ?? const [])) {
      if (tooth is! Map) continue;
      final photo = tooth['photoIndex'];
      final box = tooth['detectionIndex'];
      if (photo is! int || box is! int) continue;
      // 每个框至多选择一次，按原选择顺序连续编号。
      final target = links.remove((photo, box));
      if (target == null) continue;
      blade.selectedTeeth.add(
        SelectedTooth(
          toothNumber: blade.selectedTeeth.length + 1,
          photoIndex: target.$1,
          detectionIndex: target.$2,
        ),
      );
    }
  }

  // ── 删除 ────────────────────────────────────────────────

  /// 删除指定任务的所有文件。
  static Future<void> deleteTask(String taskId) async {
    final root = await _rootPath();
    if (!_safeId.hasMatch(taskId)) throw const FormatException('无效的任务编号');
    final taskDir = Directory('$root/$taskId');
    if (await taskDir.exists()) {
      await taskDir.delete(recursive: true);
    }
  }
}
