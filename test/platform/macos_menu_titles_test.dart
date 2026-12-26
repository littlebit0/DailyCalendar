import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// #1483: every title in the macOS menu bar has a translation in
/// `DailyMacMenu`, and "Preferences…" is connected.
void main() {
  final xib = File('macos/Runner/Base.lproj/MainMenu.xib').readAsStringSync();
  final swift = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
  final block = swift
      .split('// BEGIN MAC MENU TITLES')[1]
      .split('// END MAC MENU TITLES')[0];
  final translations = {
    for (final row in RegExp(
      r'^    "([^"]+)": \[(.*)\],$',
      multiLine: true,
    ).allMatches(block))
      row[1]!: [
        for (final value in RegExp(r'"([^"]*)"').allMatches(row[2]!)) value[1]!,
      ],
  };

  test('every menu title is translated into the four languages', () {
    // The first two are containers whose titles macOS does not show.
    final titles =
        RegExp(
            r'<menu(?:Item)? (?:key="submenu" )?title="([^"]+)"',
          ).allMatches(xib).map((match) => match[1]!).toSet()
          ..removeAll({'Main Menu', 'APP_NAME'});
    expect(titles, hasLength(greaterThan(40)));
    expect(titles.difference(translations.keys.toSet()), isEmpty);
    for (final MapEntry(:key, :value) in translations.entries) {
      expect(value, hasLength(4), reason: key);
      expect(value, isNot(contains('')), reason: key);
      expect(value.map((title) => title.contains('APP_NAME')).toSet(), {
        key.contains('APP_NAME'),
      }, reason: key);
    }
  });

  test('Preferences has an action', () {
    final item = xib.split('title="Preferences…"')[1].split('</menuItem>')[0];
    expect(item, contains('selector="openDailySettings:"'));
    expect(
      File('macos/Runner/AppDelegate.swift').readAsStringSync(),
      contains('@IBAction func openDailySettings('),
    );
  });
}
