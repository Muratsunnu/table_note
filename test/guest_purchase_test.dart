import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_note/models/plan_offer.dart';
import 'package:table_note/providers/auth_provider.dart';
import 'package:table_note/providers/subscription_provider.dart';
import 'package:table_note/services/billing_service.dart';
import 'package:table_note/services/entitlement_service.dart';

// App Store 5.1.1(v): satın almak için hesap istenmez. Hesap yoksa misafir
// oturumu açılır; misafirken alınan Premium, hesap açılınca hesaba geçer.

User _user(String id, {bool anonymous = false}) => User(
  id: id,
  appMetadata: const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-12-22T00:00:00Z',
  isAnonymous: anonymous,
);

class _Auth extends AuthProvider {
  User? current;
  bool guestFails = false;
  int guestSessions = 0;

  @override
  User? get user => current;
  @override
  bool get isSignedIn => current != null;
  @override
  bool get isAnonymous => current?.isAnonymous ?? false;
  @override
  String? get errorMessage => guestFails ? 'network' : null;
  @override
  Future<bool> ensureAnonymousSession() async {
    if (current != null) return true;
    if (guestFails) return false;
    guestSessions++;
    current = _user('guest', anonymous: true);
    return true;
  }
}

class _Store implements BillingService {
  final events = StreamController<List<PurchaseDetails>>();
  final bought = <String>[];
  int restores = 0;

  @override
  Stream<List<PurchaseDetails>> get purchases => events.stream;
  @override
  Future<List<PlanOffer>> loadPlans() async => [_yearly];
  @override
  Future<bool> purchase(ProductDetails product) async {
    bought.add(product.id);
    return true;
  }

  @override
  Future<void> restore() async => restores++;
  @override
  Future<void> complete(PurchaseDetails purchase) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Server implements EntitlementService {
  Entitlement onRefresh = const Entitlement(isPremium: false);
  Object? verifyError;
  final premium = Entitlement(
    isPremium: true,
    validUntil: DateTime.now().add(const Duration(days: 7)),
  );

  @override
  Future<Entitlement> loadCached() async => const Entitlement(isPremium: false);
  @override
  Future<Entitlement> refresh() async => onRefresh;
  @override
  Future<Entitlement> verifyPurchase({
    required String productId,
    required String verificationData,
    required String source,
  }) async {
    if (verifyError != null) throw verifyError!;
    return premium;
  }
}

final _yearly = PlanOffer(
  period: PlanPeriod.yearly,
  product: ProductDetails(
    id: 'table_note_premium_yearly',
    title: '',
    description: '',
    price: '₺199,99',
    rawPrice: 199.99,
    currencyCode: 'TRY',
  ),
  price: '₺199,99',
  rawPrice: 199.99,
  trialDays: 7,
);

PurchaseDetails _bought(PurchaseStatus status) => PurchaseDetails(
  productID: 'table_note_premium_yearly',
  verificationData: PurchaseVerificationData(
    localVerificationData: '',
    serverVerificationData: 'signed',
    source: 'app_store',
  ),
  transactionDate: null,
  status: status,
);

void main() {
  late _Auth auth;
  late _Store store;
  late _Server server;
  late SubscriptionProvider subscription;

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    store = _Store();
    server = _Server();
    subscription = SubscriptionProvider(
      auth,
      billing: store,
      entitlements: server,
    );
    addTearDown(subscription.dispose);
    addTearDown(auth.dispose);
    addTearDown(store.events.close);
    await settle();
  });

  test('hesap olmadan satın alınır; misafir oturumu sessizce açılır', () async {
    expect(subscription.suggestsAccount, isTrue);

    expect(await subscription.startPurchase(_yearly), isTrue);

    expect(auth.guestSessions, 1);
    expect(store.bought, ['table_note_premium_yearly']);
    expect(subscription.problem, isNull);
  });

  test('misafir oturumu açılamazsa mağazaya gidilmez', () async {
    auth.guestFails = true;

    expect(await subscription.startPurchase(_yearly), isFalse);

    expect(store.bought, isEmpty);
    expect(subscription.problem, isNotNull);
  });

  test('geri yükleme de hesap istemez', () async {
    await subscription.restorePurchases();

    expect(auth.guestSessions, 1);
    expect(store.restores, 1);
  });

  Future<void> buyAsGuest() async {
    await subscription.startPurchase(_yearly);
    store.events.add([_bought(PurchaseStatus.purchased)]);
    await settle();
  }

  test('misafirken alınan Premium, hesap açılınca hesaba taşınır', () async {
    await buyAsGuest();
    expect(subscription.validUntil, server.premium.validUntil);

    auth.current = _user('account');
    subscription.updateAuth(auth);
    await settle();

    // Mağaza satın almayı yeniden bildirir; sunucu onu hesaba yazar.
    expect(store.restores, 1);
    expect(subscription.suggestsAccount, isFalse);
  });

  test('hesabın zaten Premium\'u varsa taşımaya gerek yok', () async {
    await buyAsGuest();
    server.onRefresh = server.premium;

    auth.current = _user('account');
    subscription.updateAuth(auth);
    await settle();

    expect(store.restores, 0);
  });

  test('Premium almamış misafir hesap açınca geri yükleme yapılmaz', () async {
    await subscription.startPurchase(_yearly);

    auth.current = _user('account');
    subscription.updateAuth(auth);
    await settle();

    expect(store.restores, 0);
  });

  test('başka hesaba bağlı abonelik bunu söyler', () async {
    server.verifyError = const PurchaseOwnedByAccount();
    await subscription.restorePurchases();
    store.events.add([_bought(PurchaseStatus.restored)]);
    await settle();

    expect(subscription.problem, PurchaseProblem.ownedByAccount);
  });
}
