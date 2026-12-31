// Ultralytics 🚀 AGPL-3.0 License - https://ultralytics.com/license

import 'package:flutter_test/flutter_test.dart';
import 'package:ultralytics_yolo/yolo_performance_metrics.dart';

void main() {
  test('preserves the native frame timestamp through a map round trip', () {
    final metrics = YOLOPerformanceMetrics.fromMap({
      'timestamp': 1712345678123,
      'fps': 24,
      'frameNumber': 8,
      'processingTimeMs': 21.5,
      'preMs': 2,
      'inferenceMs': 18.5,
      'postMs': 1,
    });
    expect(metrics.timestamp.millisecondsSinceEpoch, 1712345678123);
    expect(
      YOLOPerformanceMetrics.fromMap(metrics.toMap()).toMap(),
      metrics.toMap(),
    );
  });

  test('accepts epoch zero and numeric milliseconds', () {
    for (final stamp in [0, -123, 234.0]) {
      final frame = YOLOPerformanceMetrics.fromMap({'timestamp': stamp});
      expect(frame.timestamp.millisecondsSinceEpoch, stamp);
    }
  });

  test('invalid fields fall back independently without losing a frame', () {
    for (final stamp in [null, 'bad', 8640000000000001, double.nan]) {
      final before = DateTime.now();
      final frame = YOLOPerformanceMetrics.fromMap({
        'timestamp': stamp,
        'processingTimeMs': 'n/a',
        'inferenceMs': double.infinity,
        'fps': false,
        'frameNumber': double.nan,
        'postMs': 2,
      });
      expect(frame.timestamp.isBefore(before), isFalse);
      expect(frame.timestamp.isAfter(DateTime.now()), isFalse);
      expect(frame.fps, 0);
      expect(frame.processingTimeMs, 0);
      expect(frame.inferenceMs, 0);
      expect(frame.frameNumber, 0);
      expect(frame.postMs, 2);
    }
  });
}
