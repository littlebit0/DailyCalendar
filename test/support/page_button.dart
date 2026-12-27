import 'package:daily/core/theme/daily_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The button that opens the page [label] ('빠른 보기', '시간표', '잊모기' or
/// '설정'), in the bottom bar or header of a phone or the side bar of a wide
/// window.
Finder pageButton(String label) => find
    .byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
              widget.properties.button == true &&
              widget.properties.label == label ||
          widget is DailyIconAction && widget.tooltip == label,
      description: 'page button $label',
    )
    .first;
