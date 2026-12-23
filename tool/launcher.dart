import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:med_time/main.dart';

/// Explicit tool invocation only. Regular test runs never modify native assets.
void main() {
  test('Export MedTime launcher mark for each native density', () async {
    Future<void> export(String path, int pixels) async {
      final recorder = PictureRecorder();
      paintLauncher(Canvas(recorder), Size.square(pixels.toDouble()));
      final picture = recorder.endRecording();
      final icon = await picture.toImage(pixels, pixels);
      final data = await icon.toByteData(format: ImageByteFormat.png);
      await File(path).writeAsBytes(data!.buffer.asUint8List());
      icon.dispose();
      picture.dispose();
    }

    const ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    final assets = jsonDecode(await File('$ios/Contents.json').readAsString());
    for (final row in assets['images']) {
      final points = double.parse(row['size'].split('x').first);
      final scale = int.parse(row['scale'][0]);
      await export('$ios/${row["filename"]}', (points * scale).round());
    }
    for (final pair in {
      'mdpi': 48,
      'hdpi': 72,
      'xhdpi': 96,
      'xxhdpi': 144,
      'xxxhdpi': 192,
    }.entries) {
      await export(
        'android/app/src/main/res/mipmap-${pair.key}/ic_launcher.png',
        pair.value,
      );
    }
  });
}
