import 'package:flutter/widgets.dart';

/// Closes the route that [context] belongs to, and nothing else.
///
/// `mounted` stays true while a dialog or sheet animates away, so popping after
/// an awaited save could close the page below it. An already closing route is
/// left alone, and a route covered by another one is removed under it.
void closeOwnRoute<T extends Object?>(BuildContext context, [T? result]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}
