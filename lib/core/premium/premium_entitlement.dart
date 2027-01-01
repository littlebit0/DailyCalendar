/// The paid features, named as the billing server names them.
enum PremiumFeature { digest, lms, duet, wallpaper, adFree }

/// What the billing server says one Google account may use.
class PremiumEntitlement {
  const PremiumEntitlement({
    this.plan,
    this.trial = false,
    this.expiresAt,
    this.founding = false,
    this.features = const {},
    this.trialAvailable = false,
  });

  /// `monthly`, `yearly`, `semester`, or null without a purchase.
  final String? plan;
  final bool trial;
  final DateTime? expiresAt;

  /// Used Daily before 2027, so [foundingFeatures] stay free for life.
  final bool founding;
  final Set<PremiumFeature> features;
  final bool trialAvailable;

  static const foundingFeatures = {
    PremiumFeature.lms,
    PremiumFeature.wallpaper,
    PremiumFeature.adFree,
  };

  bool get renews => plan == 'monthly' || plan == 'yearly';

  bool expired(DateTime now) => expiresAt?.isAfter(now) == false;

  /// What still counts at [now] without asking the server again.
  Set<PremiumFeature> activeFeatures(DateTime now) => !expired(now)
      ? features
      : founding
      ? features.intersection(foundingFeatures)
      : const {};

  /// Throws when [json] is not an answer of the server.
  factory PremiumEntitlement.fromJson(Map<String, Object?> json) {
    final names = (json['features'] as List).cast<String>();
    final expiresAt = json['expiresAt'] as String?;
    return PremiumEntitlement(
      plan: json['plan'] as String?,
      trial: json['trial'] as bool,
      expiresAt: expiresAt == null ? null : DateTime.parse(expiresAt),
      founding: json['founding'] as bool,
      features: {
        for (final feature in PremiumFeature.values)
          if (names.contains(feature.name)) feature,
      },
      trialAvailable: json['trialAvailable'] as bool,
    );
  }
}

/// The one semester pass on sale at a moment. All dates are Korean ones.
class SemesterPass {
  const SemesterPass._(this.months, this.lastDay);

  /// Months left in the semester, which is what the price depends on.
  final int months;
  final DateTime lastDay;

  String get productId => '$productPrefix$months';

  static const productPrefix = 'daily_semester_';

  /// Spring is 3/2 to 6/30 and autumn 9/1 to 12/31; null in between.
  static SemesterPass? at(DateTime now) {
    final DateTime(:year, :month, :day) = _korean(now);
    if (month >= 9) return SemesterPass._(13 - month, DateTime(year, 12, 31));
    if (month < 3 || month > 6 || (month == 3 && day == 1)) return null;
    // Spring starts on the 2nd, so the 1st still belongs to the month before.
    return SemesterPass._(
      7 - month + (day == 1 ? 1 : 0),
      DateTime(year, 6, 30),
    );
  }

  /// 10:00 on the next two days a semester pass goes on sale.
  static List<DateTime> nextStarts(DateTime now) {
    final year = _korean(now).year;
    return [
      for (final y in [year, year + 1]) ...[
        // 01:00 UTC is 10:00 in Korea.
        DateTime.utc(y, 3, 2, 1),
        DateTime.utc(y, 9, 1, 1),
      ],
    ].where((at) => at.isAfter(now)).take(2).toList();
  }

  static DateTime _korean(DateTime at) =>
      at.toUtc().add(const Duration(hours: 9));
}
