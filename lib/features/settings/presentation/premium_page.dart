import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/premium/premium_controller.dart';
import '../../../core/premium/premium_entitlement.dart';
import '../../../core/premium/premium_store.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/widgets/dialog_actions.dart';
import '../../../core/widgets/lock_screen_wallpaper_service.dart';
import 'settings_page.dart';

void openPremiumPage(BuildContext context) => unawaited(
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const PremiumPage())),
);

/// Says that a feature needs a pass, and offers one. True when the user chose
/// [continueLabel] instead.
Future<bool> showPremiumLocked(
  BuildContext context, {
  String? continueLabel,
}) async {
  final choice = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.tr('이용권이 필요한 기능이에요')),
      content: Text(
        dialogContext.tr('이미 있는 일정과 데이터는 그대로 있어요. 새로 가져오기와 갱신만 멈춰요.'),
      ),
      actions: dialogActions(dialogContext, [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(dialogContext.tr('닫기')),
        ),
        if (continueLabel != null)
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(continueLabel),
          ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.tr('이용권 보기')),
        ),
      ]),
    ),
  );
  if (choice == false && context.mounted) openPremiumPage(context);
  return choice ?? false;
}

/// Opens the native wallpaper settings. Without a pass they can still be
/// opened, to turn the wallpaper off or remove it.
Future<void> openWallpaperSettings(BuildContext context, WidgetRef ref) async {
  if (!ref.read(premiumControllerProvider).allows(PremiumFeature.wallpaper) &&
      !await showPremiumLocked(context, continueLabel: context.tr('설정 열기'))) {
    return;
  }
  await LockScreenWallpaperService.openSettings();
}

class PremiumPage extends ConsumerStatefulWidget {
  const PremiumPage({super.key});

  @override
  ConsumerState<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends ConsumerState<PremiumPage> {
  static final _privacyPolicy = Uri.https('dailycalender-privacy.netlify.app');

  List<PremiumProduct>? _products;
  String? _selected;
  var _loadingProducts = false;

  @override
  void initState() {
    super.initState();
    unawaited(Future.microtask(_reload));
  }

  /// The server first: it decides whether a trial may be offered.
  Future<void> _reload() async {
    if (!mounted || _loadingProducts) return;
    final premium = ref.read(premiumControllerProvider);
    setState(() => _loadingProducts = true);
    var products = const <PremiumProduct>[];
    try {
      await premium.refresh();
      if (premium.account != null) products = await premium.products();
    } on Object catch (error) {
      debugPrint('Products not loaded: ${error.runtimeType}');
    }
    if (!mounted) return;
    products = [...products]..sort((a, b) => _order(a).compareTo(_order(b)));
    setState(() {
      _loadingProducts = false;
      _products = products;
      if (!products.any((product) => product.id == _selected)) {
        _selected = products.firstOrNull?.id;
      }
    });
  }

  Future<void> _openAccount() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsPage.account()),
    );
    await _reload();
  }

  static int _order(PremiumProduct product) => switch (product.id) {
    'daily_premium_monthly' => 1,
    'daily_premium_yearly' => 2,
    _ => 0,
  };

  String _date(DateTime at) =>
      DateFormat.yMMMMd(context.l10n.locale.toLanguageTag()).format(at);

  @override
  Widget build(BuildContext context) {
    final premium = ref.watch(premiumControllerProvider);
    final entitlement = premium.entitlement;
    final active =
        entitlement?.plan != null && !entitlement!.expired(DateTime.now());
    final message = premium.message;
    final secondary = TextStyle(color: DailyUi.secondaryText(context));
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(title: context.tr('Daily 프리미엄')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ..._status(premium, entitlement, active: active),
                const SizedBox(height: 4),
                DailyGroupedSection(
                  label: context.tr('이용권으로 쓰는 기능'),
                  footer: context.tr('다른 기능은 모두 무료예요.'),
                  children: [
                    for (final (feature, icon, title, subtitle) in _features)
                      DailySettingsRow(
                        leading: DailySettingsIcon(icon: icon),
                        title: context.tr(title),
                        subtitle: context.tr(subtitle),
                        trailing: entitlement != null && premium.allows(feature)
                            ? Icon(
                                Icons.check_rounded,
                                color: DailyUi.primaryForeground(context),
                                semanticLabel: context.tr('이용 중'),
                              )
                            : null,
                      ),
                  ],
                ),
                if (!premium.canPurchase) ...[
                  const SizedBox(height: 16),
                  DailyInfoCallout(
                    icon: Icons.devices_outlined,
                    text: context.tr(
                      '이 기기에서는 구매할 수 없어요. iPhone, iPad, Mac, Android에서 같은 Google 계정으로 구독하면 여기서도 쓸 수 있어요.',
                    ),
                  ),
                ] else if (entitlement != null &&
                    !active &&
                    // The last answer may miss a renewal.
                    !premium.checkFailed &&
                    !premium.hasUnverifiedPurchase)
                  ..._plans(premium),
                if (message != null) ...[
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    child: DailyInfoCallout(
                      key: const ValueKey('premium-message'),
                      icon: Icons.info_outline_rounded,
                      text: context.tr(message),
                    ),
                  ),
                ],
                if (premium.hasUnverifiedPurchase) ...[
                  const SizedBox(height: 12),
                  DailyPrimaryButton(
                    label: context.tr('결제 다시 확인'),
                    busy: premium.busy,
                    onPressed: premium.busy
                        ? null
                        : () => unawaited(premium.retryPurchase()),
                  ),
                ],
                const SizedBox(height: 16),
                DailyGroupedSection(
                  children: [
                    if (premium.canPurchase) ...[
                      DailySettingsRow(
                        leading: const DailySettingsIcon(
                          icon: Icons.restore_rounded,
                        ),
                        title: context.tr('구매 복원'),
                        enabled: premium.account != null && !premium.busy,
                        onTap: () => unawaited(premium.restore()),
                      ),
                      DailySettingsRow(
                        leading: const DailySettingsIcon(
                          icon: Icons.manage_accounts_outlined,
                        ),
                        title: context.tr('구독 관리와 해지'),
                        onTap: () => _open(
                          PremiumStore.isGooglePlay
                              ? Uri.https(
                                  'play.google.com',
                                  '/store/account/subscriptions',
                                )
                              : Uri.https(
                                  'apps.apple.com',
                                  '/account/subscriptions',
                                ),
                        ),
                      ),
                      DailySettingsRow(
                        leading: const DailySettingsIcon(
                          icon: Icons.description_outlined,
                        ),
                        title: context.tr('이용약관'),
                        onTap: () => _open(
                          PremiumStore.isGooglePlay
                              ? Uri.https(
                                  'play.google.com',
                                  '/about/play-terms/',
                                )
                              : Uri.https(
                                  'www.apple.com',
                                  '/legal/internet-services/itunes/dev/stdeula/',
                                ),
                        ),
                      ),
                    ],
                    DailySettingsRow(
                      leading: const DailySettingsIcon(
                        icon: Icons.privacy_tip_outlined,
                      ),
                      title: context.tr('개인정보처리방침'),
                      onTap: () => _open(_privacyPolicy),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  context.tr(
                    '이용권은 지금 로그인한 Google 계정에 연결돼요. 이용권이 끝나도 일정과 가져온 데이터는 지워지지 않아요.',
                  ),
                  style: secondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _features = [
    (
      PremiumFeature.digest,
      Icons.auto_awesome_outlined,
      'AI 일정 정리',
      '브리핑을 AI가 읽기 쉬운 문장으로 써 줘요.',
    ),
    (
      PremiumFeature.lms,
      Icons.school_outlined,
      '학교 LMS 연결',
      '과제·퀴즈·학습 일정을 학교에서 자동으로 가져와요.',
    ),
    (
      PremiumFeature.duet,
      Icons.forum_outlined,
      'Duet 연결',
      'AI 앱과 대화하면서 Daily 일정을 확인하고 추가해요.',
    ),
    (
      PremiumFeature.wallpaper,
      Icons.wallpaper,
      '잠금화면 월간 캘린더',
      'iPhone과 iPad 잠금화면의 달력을 계속 갱신해요.',
    ),
    (PremiumFeature.adFree, Icons.block_outlined, '광고 제거', '앱에 광고가 나오지 않아요.'),
  ];

  List<Widget> _status(
    PremiumController premium,
    PremiumEntitlement? entitlement, {
    required bool active,
  }) {
    if (premium.account == null) {
      return [
        DailyGroupedSection(
          children: [
            DailySettingsRow(
              leading: const DailySettingsIcon(
                icon: Icons.account_circle_outlined,
              ),
              title: context.tr('Google 계정으로 로그인해 주세요.'),
              subtitle: context.tr('이용권은 Google 계정에 연결돼요.'),
              onTap: _openAccount,
            ),
          ],
        ),
      ];
    }
    final expiresAt = entitlement?.expiresAt;
    final until = expiresAt == null
        ? null
        : context.tr(
            '{date}까지 이용할 수 있어요.',
            // An end at midnight still belongs to the day before.
            args: {
              'date': _date(
                expiresAt.toLocal().subtract(const Duration(seconds: 1)),
              ),
            },
          );
    final title = entitlement == null
        ? premium.checking
              ? '이용권을 확인하고 있어요.'
              : '이용권을 확인하지 못했어요.'
        : !active
        ? '지금 쓰는 이용권이 없어요.'
        : entitlement.trial
        ? '무료체험 중이에요.'
        : switch (entitlement.plan) {
            'monthly' => '월간 구독을 쓰고 있어요.',
            'yearly' => '연간 구독을 쓰고 있어요.',
            _ => '학기권을 쓰고 있어요.',
          };
    return [
      DailyGroupedSection(
        children: [
          DailySettingsRow(
            key: const ValueKey('premium-status'),
            leading: const DailySettingsIcon(
              icon: Icons.workspace_premium_outlined,
            ),
            title: context.tr(title),
            subtitle: active
                ? until
                : entitlement?.founding == true
                ? null
                : premium.account,
          ),
          if (premium.signInNeeded && !premium.checking)
            DailySettingsRow(
              leading: const DailySettingsIcon(
                icon: Icons.account_circle_outlined,
              ),
              title: context.tr('Google 다시 연결'),
              subtitle: context.tr('Google Drive 연결이 끊겼어요. 다시 연결해 주세요.'),
              onTap: _openAccount,
            )
          else if (premium.checkFailed && !premium.checking)
            DailySettingsRow(
              leading: const DailySettingsIcon(icon: Icons.refresh_rounded),
              title: context.tr('다시 시도'),
              subtitle: context.tr('이용권을 확인하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.'),
              onTap: () => unawaited(_reload()),
            ),
        ],
      ),
      if (entitlement?.founding == true) ...[
        const SizedBox(height: 12),
        DailyInfoCallout(
          icon: Icons.favorite_border_rounded,
          text: context.tr(
            '전부터 Daily를 써 주셔서 학교 LMS 연결, 잠금화면 월간 캘린더, 광고 제거는 계속 무료예요.',
          ),
        ),
      ],
    ];
  }

  List<Widget> _plans(PremiumController premium) {
    final products = _products;
    if (products == null || (products.isEmpty && _loadingProducts)) {
      return const [
        SizedBox(height: 24),
        Center(child: CircularProgressIndicator()),
      ];
    }
    final selected = products.where((p) => p.id == _selected).firstOrNull;
    if (selected == null) {
      return [
        const SizedBox(height: 16),
        DailyInfoCallout(
          icon: Icons.info_outline_rounded,
          text: context.tr('판매 중인 이용권을 불러오지 못했어요.'),
        ),
        DailySecondaryButton(
          label: context.tr('다시 시도'),
          onPressed: _loadingProducts ? null : () => unawaited(_reload()),
        ),
      ];
    }
    return [
      const SizedBox(height: 4),
      DailyGroupedSection(
        label: context.tr('이용권 고르기'),
        children: [
          for (final product in products)
            Semantics(
              selected: product.id == selected.id,
              child: DailySettingsRow(
                key: ValueKey(product.id),
                leading: Icon(
                  product.id == selected.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: DailyUi.primaryForeground(context),
                ),
                title: _planName(product),
                subtitle: product.freeTrial
                    ? context.tr('1개월 무료체험')
                    : product.id.startsWith(SemesterPass.productPrefix)
                    ? context.tr('자동으로 갱신되지 않아요')
                    : null,
                trailing: Text(
                  _priceLabel(product),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                enabled: !premium.busy,
                onTap: () => setState(() => _selected = product.id),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      for (final line in _terms(selected))
        Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(line)),
      const SizedBox(height: 12),
      DailyPrimaryButton(
        key: const ValueKey('premium-buy'),
        label: context.tr(
          selected.freeTrial
              ? '무료체험 시작하기'
              : selected.id.startsWith(SemesterPass.productPrefix)
              ? '학기권 사기'
              : '구독하기',
        ),
        busy: premium.busy,
        onPressed: premium.busy ? null : () => unawaited(premium.buy(selected)),
      ),
    ];
  }

  String _planName(PremiumProduct product) => switch (product.id) {
    'daily_premium_monthly' => context.tr('월간 구독'),
    'daily_premium_yearly' => context.tr('연간 구독'),
    _ => context.tr(
      '학기권 {count}개월',
      args: {'count': product.id.substring(SemesterPass.productPrefix.length)},
    ),
  };

  String _priceLabel(PremiumProduct product) => switch (product.id) {
    'daily_premium_monthly' => context.tr(
      '월 {price}',
      args: {'price': product.price},
    ),
    'daily_premium_yearly' => context.tr(
      '연 {price}',
      args: {'price': product.price},
    ),
    _ => product.price,
  };

  /// What is charged, when, and how to stop it, before the user pays.
  List<String> _terms(PremiumProduct product) {
    final price = {'price': product.price};
    if (product.id.startsWith(SemesterPass.productPrefix)) {
      final lastDay = SemesterPass.at(DateTime.now())?.lastDay;
      return [
        if (lastDay != null)
          context.tr('{date}까지 이용할 수 있어요.', args: {'date': _date(lastDay)}),
        context.tr('오늘 한 번만 결제해요: {price}', args: price),
        context.tr('자동으로 갱신되지 않아요. 해지할 필요가 없어요.'),
      ];
    }
    final yearly = product.id == 'daily_premium_yearly';
    final now = DateTime.now();
    // A month later, or the last day of a shorter month.
    final monthEnd = DateTime(now.year, now.month + 2, 0).day;
    final charge = DateTime(
      now.year,
      now.month + 1,
      now.day > monthEnd ? monthEnd : now.day,
    );
    return [
      if (product.freeTrial) ...[
        context.tr(
          yearly
              ? '오늘부터 1개월은 무료예요. {date}부터 해마다 자동으로 결제돼요: {price}'
              : '오늘부터 1개월은 무료예요. {date}부터 달마다 자동으로 결제돼요: {price}',
          args: {...price, 'date': _date(charge)},
        ),
        context.tr('무료체험이 끝나기 24시간 전까지 해지하면 결제되지 않아요.'),
      ] else
        context.tr(
          yearly
              ? '오늘 결제하고, 해지할 때까지 해마다 자동으로 결제돼요: {price}'
              : '오늘 결제하고, 해지할 때까지 달마다 자동으로 결제돼요: {price}',
          args: price,
        ),
      context.tr(
        PremiumStore.isGooglePlay
            ? '해지는 아래 ‘구독 관리와 해지’나 Google Play의 정기 결제에서 할 수 있어요.'
            : '해지는 아래 ‘구독 관리와 해지’나 App Store의 구독에서 할 수 있어요. 다음 결제 24시간 전까지 해지해 주세요.',
      ),
    ];
  }

  Future<void> _open(Uri uri) async {
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      // Told below.
    }
    if (opened || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.tr('처리하지 못했어요. 잠시 후 다시 시도해 주세요.'))),
    );
  }
}
