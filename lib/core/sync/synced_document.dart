import 'package:flutter/foundation.dart';

/// The content of a Drive file that holds one kind of data for the whole
/// account, merged value by value.
abstract interface class SyncedDocument {
  bool get isEmpty;
  bool sameAs(covariant SyncedDocument other);
  SyncedDocument merge(covariant SyncedDocument other);
  Map<String, Object?> toJson();
}

/// The saved copy of a [SyncedDocument] on this device.
abstract interface class SyncedDocumentStore {
  /// Bumped only by local edits, so the sync service can queue an upload.
  ValueNotifier<int> get localRevisionNotifier;

  /// Why the saved copy cannot be read; null when it can.
  Object? get loadError;
  bool get hasPendingSync;
  SyncedDocument syncDocument();

  /// Merges a downloaded document into the saved copy.
  Future<void> mergeSyncDocument(
    covariant SyncedDocument remote, {
    VoidCallback? validateSession,
  });

  /// Merges a document that is now on Drive; edits made since stay pending.
  Future<void> acknowledgeSyncDocument(
    covariant SyncedDocument uploaded, {
    VoidCallback? validateSession,
  });

  /// Marks the saved copy for upload because Drive has no such file.
  Future<void> markMissingFromDrive({VoidCallback? validateSession});
}
