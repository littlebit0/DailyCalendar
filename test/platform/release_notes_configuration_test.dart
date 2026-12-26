import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String source(String path) => File(path).readAsStringSync();

  test('Release installers publish the notes of the tagged version', () {
    final workflow = source('.github/workflows/release-installers.yml');

    expect(workflow, isNot(contains('body_path: docs/RELEASE_NOTES_4.0.0.md')));
    expect(
      workflow,
      contains(
        r'body_path: docs/RELEASE_NOTES_${{ steps.assets.outputs.version }}.md',
      ),
    );
    expect(workflow, contains(r'docs/RELEASE_NOTES_${version}.md is missing'));
  });

  test(
    'Both release workflows check the version first and build one commit',
    () {
      for (final name in ['release-installers', 'release-apple']) {
        final workflow = source('.github/workflows/$name.yml');
        expect(
          workflow,
          contains('uses: ./.github/workflows/resolve-release.yml'),
        );
        expect(workflow, contains('uses: ./.github/workflows/build-apple.yml'));
        expect(workflow, contains('  verify:\n    needs: resolve\n'));
        // Every checkout of the app is the resolved commit, not the movable tag.
        expect(
          RegExp(
            r'^ +ref: (.*)$',
            multiLine: true,
          ).allMatches(workflow).map((match) => match.group(1)).toSet(),
          {r'${{ needs.resolve.outputs.sha }}'},
        );
      }
      expect(
        source('.github/workflows/release-linux.yml'),
        contains(r'ref: ${{ inputs.sha || inputs.tag ||'),
      );
    },
  );

  test('The APT channel is published only after Platform Builds passed', () {
    final workflow = source('.github/workflows/release-linux.yml');
    expect(workflow, contains('    needs: [verify, build]\n'));
    expect(
      workflow,
      contains(
        '    uses: ./.github/workflows/require-platform-builds.yml\n'
        '    with:\n'
        r'      tag: ${{ inputs.tag || github.event.release.tag_name }}'
        '\n      allow_published: true\n',
      ),
    );
  });

  test('4.1.0 notes ask to update every device for unscheduled courses', () {
    final notes = source('docs/RELEASE_NOTES_4.1.0.md');

    expect(notes, contains('모든 기기를 4.1.0 이상으로 업데이트'));
    expect(notes, contains('일정·설정 복원도 함께 멈춥니다'));
    expect(notes, contains('지우지 않고'));
  });
}
