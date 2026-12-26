import 'dart:io';

import 'package:timetable_asset_packer/timetable_asset_packer.dart';

/// Flutter가 자산마다 `--input`과 `--output`을 주고 부른다(pubspec.yaml의 transformers).
void main(List<String> arguments) {
  String path(String name) => arguments
      .firstWhere((argument) => argument.startsWith('--$name='))
      .substring(name.length + 3);
  final input = File(path('input'));
  // 디버그 실행과 테스트는 원본을 그대로 써서 빠르게 시작한다.
  if (Platform.environment['FLUTTER_BUILD_MODE'] == 'debug') {
    input.copySync(path('output'));
    return;
  }
  File(
    path('output'),
  ).writeAsStringSync(packTimetableAsset(input.readAsStringSync()));
}
