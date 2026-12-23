enum AccountRemovalKind {
  /// Deletes this device's data only.
  logout,

  /// Withdrawal: deletes the Drive backup, this device's data and the account.
  delete,

  /// Deletes the Drive backup and unlinks Google; device data stays.
  disconnect,
}

/// A removal that has started and not finished. It is stored before the first
/// deletion, so the next app start knows about one that was cut off.
class AccountRemoval {
  const AccountRemoval(this.kind, {this.driveCleared = false});

  final AccountRemovalKind kind;

  /// The whole Drive backup is gone, so resuming needs no Google session.
  final bool driveCleared;

  String encode() => driveCleared ? '${kind.name}/driveCleared' : kind.name;

  static AccountRemoval? decode(String? raw) {
    if (raw == null) return null;
    final parts = raw.split('/');
    final kind = AccountRemovalKind.values.asNameMap()[parts.first];
    return kind == null
        ? null
        : AccountRemoval(kind, driveCleared: parts.length > 1);
  }
}
