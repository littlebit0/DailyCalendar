import 'package:daily/core/premium/premium_entitlement.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Midnight in Korea at the start of the day.
  DateTime korea(int month, int day, {int year = 2027}) =>
      DateTime.utc(year, month, day).subtract(const Duration(hours: 9));
  const second = Duration(seconds: 1);

  test('the pass on sale changes at midnight in Korea', () {
    final starts = {
      korea(3, 2): 4,
      korea(4, 2): 3,
      korea(5, 2): 2,
      korea(6, 2): 1,
      korea(7, 1): null,
      korea(9, 1): 4,
      korea(10, 1): 3,
      korea(11, 1): 2,
      korea(12, 1): 1,
      korea(1, 1, year: 2028): null,
    };
    int? before;
    for (final MapEntry(key: start, value: months) in starts.entries) {
      expect(SemesterPass.at(start.subtract(second))?.months, before);
      expect(SemesterPass.at(start)?.months, months);
      before = months;
    }
    expect(SemesterPass.at(korea(4, 1))?.productId, 'daily_semester_4');
    expect(SemesterPass.at(korea(3, 2))?.lastDay, DateTime(2027, 6, 30));
    expect(SemesterPass.at(korea(12, 1))?.lastDay, DateTime(2027, 12, 31));
  });

  test('the next two sales start on 3/2 and 9/1 at 10:00 in Korea', () {
    final spring = DateTime.utc(2027, 3, 2, 1);
    final autumn = DateTime.utc(2027, 9, 1, 1);
    expect(SemesterPass.nextStarts(korea(1, 1)), [spring, autumn]);
    expect(SemesterPass.nextStarts(spring), [
      autumn,
      DateTime.utc(2028, 3, 2, 1),
    ]);
    expect(SemesterPass.nextStarts(korea(12, 31)), [
      DateTime.utc(2028, 3, 2, 1),
      DateTime.utc(2028, 9, 1, 1),
    ]);
  });

  test('a founding user keeps three features after a plan ends', () {
    final end = DateTime.utc(2027, 5, 1);
    PremiumEntitlement entitlement({required bool founding}) =>
        PremiumEntitlement(
          plan: 'monthly',
          expiresAt: end,
          founding: founding,
          features: PremiumFeature.values.toSet(),
        );
    final paid = entitlement(founding: false);
    expect(
      paid.activeFeatures(end.subtract(second)),
      PremiumFeature.values.toSet(),
    );
    expect(paid.activeFeatures(end), isEmpty);
    expect(entitlement(founding: true).activeFeatures(end), {
      PremiumFeature.lms,
      PremiumFeature.wallpaper,
      PremiumFeature.adFree,
    });
  });
}
