import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Relative links in the tracked Markdown files must lead to tracked files
/// (#1345). External sites are not checked.
void main() {
  final fence = RegExp(r'^\s*(```|~~~)');
  final link = RegExp(r'\]\(\s*<?([^)\s>]+)');

  Iterable<({int line, String target})> relativeLinks(String text) sync* {
    var fenced = false;
    for (final (index, line) in text.split('\n').indexed) {
      if (fence.hasMatch(line)) fenced = !fenced;
      if (fenced) continue;
      for (final match in link.allMatches(line)) {
        final target = match[1]!;
        if (target.startsWith(RegExp('[a-zA-Z][a-zA-Z0-9+.-]*:|#|//'))) {
          continue;
        }
        yield (
          line: index + 1,
          target: Uri.decodeFull(target.split('#').first),
        );
      }
    }
  }

  test('finds relative links outside code blocks', () {
    expect(
      relativeLinks(
        '[a](docs/a.md#x) [b](https://b.example)\n'
        '```\n[c](c.md)\n```\n[d](#d) ![e](e%20f.png "t")',
      ).toList(),
      [(line: 1, target: 'docs/a.md'), (line: 5, target: 'e f.png')],
    );
  });

  test('tracked Markdown has no broken relative link', () {
    final listed = Process.runSync('git', ['ls-files', '-z']);
    expect(listed.exitCode, 0, reason: '${listed.stderr}');
    final files = (listed.stdout as String).split('\u0000')
      ..removeWhere((path) => path.isEmpty);
    final known = {
      for (final file in files)
        for (var path = file; path != '.'; path = p.posix.dirname(path)) path,
    };
    final documents = files.where(
      (path) => path.endsWith('.md') && !path.startsWith('third_party/'),
    );
    expect(documents, isNotEmpty);
    expect([
      for (final document in documents)
        for (final (:line, :target) in relativeLinks(
          File(document).readAsStringSync(),
        ))
          if (!known.contains(
            p.posix.normalize(p.posix.join(p.posix.dirname(document), target)),
          ))
            '$document:$line $target',
    ], isEmpty);
  });
}
