import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:provider/provider.dart';
import 'package:table_note/l10n/app_localizations.dart';
import 'package:table_note/models/plan_offer.dart';
import 'package:table_note/providers/auth_provider.dart';
import 'package:table_note/providers/subscription_provider.dart';
import 'package:table_note/screens/account_screen.dart';
import 'package:table_note/screens/premium_screen.dart';
import 'package:table_note/screens/premium_welcome_screen.dart';

class _FakeSubscription extends ChangeNotifier implements SubscriptionProvider {
  List<PlanOffer> offers = const [];
  final bought = <PlanPeriod>[];
  int reloads = 0;

  bool premium = false;
  bool noAccount = false;
  bool verifying = false;
  bool pending = false;
  bool completed = false;
  DateTime? until;

  @override
  bool get isVerifying => verifying;
  @override
  bool get hasPendingPurchase => pending;
  @override
  DateTime? get validUntil => until;
  @override
  bool takePurchaseCompleted() {
    final value = completed;
    completed = false;
    return value;
  }

  /// Mağaza ödemeyi aldı ve sunucu doğruladı.
  void finishPurchase() {
    verifying = false;
    premium = true;
    completed = true;
    until = DateTime(2026, 10, 17);
    notifyListeners();
  }

  @override
  bool get isPremium => premium;
  @override
  bool get isLoading => false;
  @override
  bool get suggestsAccount => noAccount;

  @override
  bool get showsSamplePlans => false;
  PurchaseProblem? failure;
  @override
  String? get errorMessage => failure?.name;
  @override
  PurchaseProblem? get problem => failure;
  @override
  List<PlanOffer> get plans => offers;
  @override
  PlanOffer? plan(PlanPeriod period) =>
      offers.where((offer) => offer.period == period).firstOrNull;
  @override
  Future<bool> startPurchase(PlanOffer plan) async {
    bought.add(plan.period);
    return true;
  }

  @override
  Future<void> reloadPlans() async => reloads++;

  @override
  void clearProblem() {
    failure = null;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Giriş ekranını gerçekten geçebilmek için: her giriş başarılıdır.
class _FakeAuth extends AuthProvider {
  bool signedIn = false;
  @override
  bool get isAvailable => true;
  @override
  bool get isSignedIn => signedIn;
  @override
  bool get isAnonymous => false;
  @override
  Future<bool> signInWithEmail(String email, String password) async {
    signedIn = true;
    notifyListeners();
    return true;
  }
}

PlanOffer _offer(PlanPeriod period, String price, double raw, {int? trial}) =>
    PlanOffer(
      period: period,
      product: ProductDetails(
        id: period.name,
        title: period.name,
        description: '',
        price: price,
        rawPrice: raw,
        currencyCode: 'TRY',
      ),
      price: price,
      rawPrice: raw,
      trialDays: trial,
    );

final _en = AppLocalizations(const Locale('en'));

void main() {
  late _FakeSubscription subscription;

  Future<void> open(
    WidgetTester tester, {
    _FakeAuth? auth,
    // Doğrulama sürerken düğmedeki halka hiç durmaz; ekran "yerleşmez".
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(subscription.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SubscriptionProvider>.value(
            value: subscription,
          ),
          if (auth != null)
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('tr'), Locale('en')],
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const PremiumScreen(),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
  }

  testWidgets('gizlilik politikası hep, kullanım koşulları App Store\'da', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..offers = [_offer(PlanPeriod.yearly, '₺249,99', 249.99, trial: 7)];
    await open(tester);
    expect(find.byKey(const ValueKey('privacy-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('terms-link')), findsNothing);

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      subscription = _FakeSubscription()
        ..offers = [_offer(PlanPeriod.yearly, '₺249,99', 249.99, trial: 7)];
      await open(tester);
      expect(find.byKey(const ValueKey('privacy-link')), findsOneWidget);
      expect(find.byKey(const ValueKey('terms-link')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('prices, trial and saving all come from the store', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..offers = [
        _offer(PlanPeriod.yearly, '₺249,99', 249.99, trial: 14),
        _offer(PlanPeriod.monthly, '₺39,99', 39.99),
      ];
    await open(tester);

    // Mağaza ne dediyse o: uygulamada yazılı bir fiyat ya da süre yok.
    expect(find.text('₺249,99 / ${_en.perYear}'), findsOneWidget);
    expect(find.text('₺39,99 / ${_en.perMonth}'), findsOneWidget);
    expect(find.text(_en.trialBadge(14)), findsOneWidget);
    expect(find.text(_en.savingBadge(48)), findsOneWidget);
    expect(find.text(_en.startTrial(14)), findsOneWidget);
    // Ne zaman, ne kadar ücretleneceği düğmenin altında tek satırda yazar.
    expect(
      find.text(_en.trialTerms(14, '₺249,99', _en.perYear, 'Google Play')),
      findsOneWidget,
    );
    expect(find.text(_en.premiumKeepsData), findsOneWidget);
  });

  testWidgets('the monthly plan promises no trial it does not have', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..offers = [
        _offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7),
        _offer(PlanPeriod.monthly, '₺29,99', 29.99),
      ];
    await open(tester);

    await tester.tap(find.byKey(const ValueKey('plan-monthly')));
    await tester.pumpAndSettle();
    expect(find.text(_en.subscribeNow), findsOneWidget);
    expect(
      find.text(_en.renewalTerms('₺29,99', _en.perMonth, 'Google Play')),
      findsOneWidget,
    );
    // Denemesi olmayan pakette "bugün ödeme alınmaz" yazmaz.
    expect(
      find.text(_en.trialTerms(7, '₺199,99', _en.perYear, 'Google Play')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('plan-buy')));
    await tester.pumpAndSettle();
    expect(subscription.bought, [PlanPeriod.monthly]);
  });

  // App Store 5.1.1(v): satın almak için hesap istenmez. Hesap yalnızca
  // önerilir; Premium'u diğer cihazlarda da açar.
  testWidgets('without an account the purchase starts right away', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..noAccount = true
      ..offers = [
        _offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7),
        _offer(PlanPeriod.monthly, '₺29,99', 29.99),
      ];
    await open(tester);

    expect(find.text(_en.startTrial(7)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-buy')));
    await tester.pumpAndSettle();

    expect(find.byType(AccountScreen), findsNothing);
    expect(subscription.bought, [PlanPeriod.yearly]);
  });

  testWidgets('an account is offered, not required', (tester) async {
    subscription = _FakeSubscription()
      ..noAccount = true
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    final auth = _FakeAuth();
    addTearDown(auth.dispose);
    await open(tester, auth: auth);

    await tester.tap(find.byKey(const ValueKey('premium-account-hint')));
    await tester.pumpAndSettle();

    expect(find.byType(AccountScreen), findsOneWidget);
    expect(subscription.bought, isEmpty);
  });

  testWidgets('with an account the hint is gone', (tester) async {
    subscription = _FakeSubscription()
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester);

    expect(find.byKey(const ValueKey('premium-account-hint')), findsNothing);
  });

  testWidgets('a subscription owned by an account says where it is', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..noAccount = true
      ..failure = PurchaseProblem.ownedByAccount
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester);

    expect(find.text(_en.purchaseOwnedByAccount), findsOneWidget);
  });

  testWidgets('narrow phone, large text: nothing overflows', (tester) async {
    subscription = _FakeSubscription()
      ..noAccount = true
      ..failure = PurchaseProblem.ownedByAccount
      ..offers = [
        _offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7),
        _offer(PlanPeriod.monthly, '₺29,99', 29.99),
      ];
    tester.view.physicalSize = const Size(320, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(subscription.dispose);
    for (final locale in const [Locale('tr'), Locale('en')]) {
      await tester.pumpWidget(
        ChangeNotifierProvider<SubscriptionProvider>.value(
          value: subscription,
          child: MaterialApp(
            locale: locale,
            supportedLocales: const [Locale('tr'), Locale('en')],
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const PremiumScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('while the purchase is verified the button waits', (
    tester,
  ) async {
    // Mağaza penceresi kapandı, sunucu henüz doğrulamadı: düğme eski hâliyle
    // durursa kişi yeniden basar.
    subscription = _FakeSubscription()
      ..verifying = true
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester, settle: false);

    expect(find.text(_en.verifyingPurchase), findsOneWidget);
    expect(find.text(_en.startTrial(7)), findsNothing);
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('plan-buy')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('a payment awaiting approval is explained', (tester) async {
    subscription = _FakeSubscription()
      ..pending = true
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester);

    expect(find.text(_en.purchasePending), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('plan-buy')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('a purchase the server could not verify is not blamed on the '
      'internet', (tester) async {
    subscription = _FakeSubscription()
      ..failure = PurchaseProblem.verification
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester);

    // Ödeme mağazada duruyor; kullanıcıya kaybolmadığı ve ne yapacağı söylenir.
    expect(find.text(_en.purchaseNotVerified), findsOneWidget);
    expect(find.text(_en.purchaseNoConnection), findsNothing);
  });

  testWidgets('a real connection problem says so', (tester) async {
    subscription = _FakeSubscription()
      ..failure = PurchaseProblem.network
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester);

    expect(find.text(_en.purchaseNoConnection), findsOneWidget);
    expect(find.text(_en.purchaseNotVerified), findsNothing);
  });

  testWidgets('the problem sits right above the buy button', (tester) async {
    subscription = _FakeSubscription()
      ..failure = PurchaseProblem.verification
      ..offers = [
        _offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7),
        _offer(PlanPeriod.monthly, '₺29,99', 29.99),
      ];
    await open(tester);

    final problem = tester.getRect(
      find.byKey(const ValueKey('purchase-problem')),
    );
    final buy = tester.getRect(find.byKey(const ValueKey('plan-buy')));
    // Düğmeye bakan hatayı da görür: hemen üstündedir, araya bir şey girmez.
    expect(problem.bottom, lessThanOrEqualTo(buy.top));
    expect(buy.top - problem.bottom, lessThan(24));

    // Başka paket seçen kişi yeniden deneyecek; eski hata kalkar.
    await tester.tap(find.byKey(const ValueKey('plan-monthly')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('purchase-problem')), findsNothing);
  });

  testWidgets('a completed purchase opens the welcome screen once', (
    tester,
  ) async {
    subscription = _FakeSubscription()
      ..verifying = true
      ..offers = [_offer(PlanPeriod.yearly, '₺199,99', 199.99, trial: 7)];
    await open(tester, settle: false);

    subscription.finishPurchase();
    await tester.pumpAndSettle();

    expect(find.byType(PremiumWelcomeScreen), findsOneWidget);
    // Premium ekranının yerini alır; geri dönünce satın alma ekranı çıkmaz.
    expect(find.byType(PremiumScreen), findsNothing);
    expect(find.text(_en.premiumWelcomeTitle), findsOneWidget);
    expect(find.byKey(const ValueKey('premium-valid-until')), findsOneWidget);
    expect(find.textContaining('Oct 17, 2026'), findsOneWidget);
  });

  testWidgets('Premium that was already active shows no welcome', (
    tester,
  ) async {
    // Açılışta hakkın okunması ya da geri yükleme kutlama açmaz.
    subscription = _FakeSubscription()
      ..premium = true
      ..until = DateTime(2026, 10, 30);
    await open(tester);

    expect(find.byType(PremiumWelcomeScreen), findsNothing);
    expect(find.text(_en.premiumActive), findsOneWidget);
    // Ne zamana kadar geçerli olduğu ve nereden yönetileceği yazar.
    expect(find.textContaining('Oct 30, 2026'), findsOneWidget);
    expect(find.text(_en.manageSubscription), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-buy')), findsNothing);
  });

  testWidgets('without the store no price is invented', (tester) async {
    subscription = _FakeSubscription();
    await open(tester);

    expect(find.text(_en.priceUnavailable), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-buy')), findsNothing);
    expect(find.textContaining('₺'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plans-retry')));
    await tester.pump();
    expect(subscription.reloads, 1);
  });
}
