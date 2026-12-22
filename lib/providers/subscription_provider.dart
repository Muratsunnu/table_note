import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../config/app_config.dart';
import '../models/plan_offer.dart';
import '../services/billing_service.dart';
import '../services/entitlement_service.dart';
import 'auth_provider.dart';

/// Satın alma ekranında gösterilen hatanın türü.
enum PurchaseProblem {
  /// İnternete ulaşılamadı.
  network,

  /// Mağaza ödemeyi aldı ama sunucu doğrulayamadı; satın alma kaybolmaz.
  verification,

  /// Abonelik başka bir hesaba bağlı; misafir oturumuna geçmez. Kişi o
  /// hesapla giriş yapmalı.
  ownedByAccount,

  /// Mağazadan ya da başka bir yerden gelen hata.
  other,
}

class SubscriptionProvider extends ChangeNotifier {
  // Geliştirme derlemesinde Premium açık sayılır ki özellikler mağaza
  // kurulmadan denenebilsin. Ayarlardaki geliştirici anahtarı bunu kapatıp
  // ücretsiz kullanıcının gördüğünü gösterir. Release derlemesinde kDebugMode
  // false olduğu için ikisinin de etkisi yoktur.
  bool _debugFreeUser = false;

  final BillingService _billing;
  final EntitlementService _entitlements;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  AuthProvider _auth;
  String? _authUserId;
  // Hesap açılınca misafirken alınan aboneliğin taşınması için: bir önceki
  // kimlik misafir miydi.
  bool _authIsGuest = false;
  bool _disposed = false;
  List<PlanOffer> _plans = const [];
  bool _isPremium = false;
  bool _isLoading = true;
  bool _isVerifying = false;
  bool _purchasePending = false;
  bool _purchaseCompleted = false;
  String? _errorMessage;
  PurchaseProblem _problem = PurchaseProblem.other;
  DateTime? _validUntil;

  /// Ücretsiz sınırlar gelmeden önceki sürümden gelen kullanıcı. Tablo,
  /// çetele ve şablon sayısında sınırsız kalır; sesle doldurma, bulut ve
  /// paylaşım gibi yeni özellikler onun için de Premium'dur.
  final bool legacyUnlimited;

  SubscriptionProvider(
    this._auth, {
    BillingService? billing,
    EntitlementService? entitlements,
    this.legacyUnlimited = false,
  }) : _billing = billing ?? BillingService(),
       _entitlements = entitlements ?? EntitlementService() {
    _authUserId = _auth.user?.id;
    _authIsGuest = _auth.isAnonymous;
    _purchaseSubscription = _billing.purchases.listen(
      _handlePurchases,
      onError: (Object error) {
        _fail(error);
        _isLoading = false;
        notifyListeners();
      },
    );
    _initialize();
  }

  bool get isPremium => kDebugMode ? !_debugFreeUser : _isPremium;

  /// Geliştirme derlemesinde uygulama ücretsiz kullanıcı gibi mi davranıyor.
  bool get debugFreeUser => kDebugMode && _debugFreeUser;

  /// Yalnızca geliştirme derlemesinde: sınırları, Premium'a yönlendirmeleri
  /// ve satın alma ekranını görmek için ücretsiz kullanıcıya geçer.
  void setDebugFreeUser(bool value) {
    if (!kDebugMode || _debugFreeUser == value) return;
    _debugFreeUser = value;
    notifyListeners();
  }

  /// Satın alma ekranındaki paketler mağazadan değil, örnek mi. Yalnızca
  /// geliştirme derlemesinde, mağaza ürünleri henüz yokken doğrudur.
  bool get showsSamplePlans => debugFreeUser && _plans.isEmpty;

  /// Tablo, çetele ve şablon oluştururken sınır uygulanmıyor mu.
  bool get hasUnlimitedPlan => isPremium || legacyUnlimited;
  bool get isLoading => _isLoading;

  /// Mağaza ödemeyi aldı, sunucu doğruluyor. Bu bir iki saniyede satın alma
  /// düğmesi bekler; yoksa kişi "bir şey olmadı" deyip yeniden basabilir.
  bool get isVerifying => _isVerifying;

  /// Ödeme mağazada onay bekliyor (onayı geciken ödeme yöntemleri). Onay
  /// gelince Premium kendiliğinden açılır.
  bool get hasPendingPurchase => _purchasePending;

  /// Az önce tamamlanmış bir satın alma var mı. Yalnızca bir kez true döner;
  /// teşekkür ekranını açan taraf bununla haberdar olur. Geri yükleme ve
  /// açılıştaki hak kontrolü bunu tetiklemez.
  bool takePurchaseCompleted() {
    final completed = _purchaseCompleted;
    _purchaseCompleted = false;
    return completed;
  }

  /// Hesap yok: satın alma yine yapılır (App Store 5.1.1(v) hesap
  /// istenmesine izin vermez), ekran yalnızca hesabın faydasını söyler.
  /// Misafirken alınan Premium o cihazda kalır; hesap açılınca hesaba geçer.
  bool get suggestsAccount => !_auth.hasAccount;

  /// Mağazanın sunduğu paketler, fiyatlarıyla. Mağazaya ulaşılamadıysa
  /// boştur; uygulama kendi başına fiyat göstermez.
  List<PlanOffer> get plans => showsSamplePlans ? _samplePlans : _plans;

  PlanOffer? plan(PlanPeriod period) {
    for (final plan in plans) {
      if (plan.period == period) return plan;
    }
    return null;
  }

  // Satın alma ekranı mağaza kurulmadan görülebilsin diye; yalnızca
  // geliştirme derlemesinde kullanılır, satın alınamaz.
  static final List<PlanOffer> _samplePlans = [
    for (final (period, price, raw, trial) in [
      (PlanPeriod.yearly, '₺199,99', 199.99, 7),
      (PlanPeriod.monthly, '₺29,99', 29.99, null),
    ])
      PlanOffer(
        period: period,
        product: ProductDetails(
          id: AppConfig.premiumProductIds[period]!,
          title: '',
          description: '',
          price: price,
          rawPrice: raw,
          currencyCode: 'TRY',
        ),
        price: price,
        rawPrice: raw,
        trialDays: trial,
      ),
  ];

  String? get errorMessage => _errorMessage;

  /// Son hatanın türü; hata yoksa null. Ekran buna göre ne yapılacağını
  /// söyler: her hatada "internetini kontrol et" demek yanıltır.
  PurchaseProblem? get problem => _errorMessage == null ? null : _problem;

  void _fail(Object? error, {bool verifying = false}) {
    _errorMessage = error?.toString() ?? 'unknown';
    _problem = error is PurchaseOwnedByAccount
        ? PurchaseProblem.ownedByAccount
        : _isNetworkError(error)
        ? PurchaseProblem.network
        : verifying
        ? PurchaseProblem.verification
        : PurchaseProblem.other;
  }

  static bool _isNetworkError(Object? error) {
    if (error is SocketException || error is TimeoutException) return true;
    final text = error.toString();
    return text.contains('SocketException') ||
        text.contains('ClientException') ||
        text.contains('Failed host lookup') ||
        text.contains('TimeoutException');
  }

  DateTime? get validUntil => _validUntil;

  void updateAuth(AuthProvider auth) {
    _auth = auth;
    final wasGuest = _authIsGuest;
    _authIsGuest = auth.isAnonymous;
    final userId = auth.user?.id;
    if (_authUserId == userId) return;
    // Misafirken Premium alan kişi hesap açtı ya da hesabına girdi.
    final carryOver = _isPremium && wasGuest && auth.hasAccount;
    _authUserId = userId;
    _apply(const Entitlement(isPremium: false));
    _errorMessage = null;
    // ProxyProvider calls this during build; defer listener notifications.
    scheduleMicrotask(() async {
      if (_disposed || _authUserId != userId) return;
      notifyListeners();
      if (userId == null) return;
      await refreshEntitlement();
      if (carryOver) await _carryOverGuestPurchase(userId);
    });
  }

  /// Misafirken alınan abonelik hesaba geçer: mağaza satın almayı yeniden
  /// bildirir, sunucu onu yeni hesaba yazar. Kişiye bir şey sorulmaz;
  /// geri yükleme düğmesine basması gerekmez. Hesabın zaten Premium'u
  /// varsa dokunulmaz.
  Future<void> _carryOverGuestPurchase(String userId) async {
    if (_disposed || _authUserId != userId || _isPremium) return;
    try {
      await _billing.restore();
    } catch (error) {
      // Kişi geri yükleme düğmesiyle yine taşıyabilir.
      debugPrint('Misafir aboneliği hesaba taşınamadı: $error');
    }
  }

  /// Satın alma sunucuda bir kimliğe yazılır. Hesap yoksa sessizce misafir
  /// oturumu açılır; kişi form görmez, e-posta vermez.
  Future<bool> _ensureSession() async {
    if (_auth.isSignedIn) return true;
    if (!await _auth.ensureAnonymousSession() || _auth.user == null) {
      _fail(_auth.errorMessage ?? 'session_unavailable');
      return false;
    }
    _authUserId = _auth.user!.id;
    _authIsGuest = _auth.isAnonymous;
    return true;
  }

  Future<void> _initialize() async {
    try {
      final userId = _authUserId;
      final cached = await _entitlements.loadCached();
      if (_authUserId == userId) _apply(cached);
      _plans = await _billing.loadPlans();
      if (_auth.isSignedIn) await refreshEntitlement(notify: false);
    } catch (error) {
      _fail(error);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshEntitlement({bool notify = true}) async {
    final userId = _authUserId;
    try {
      final entitlement = await _entitlements.refresh();
      if (_disposed || _authUserId != userId) return;
      _apply(entitlement);
      _errorMessage = null;
    } catch (error) {
      if (_disposed || _authUserId != userId) return;
      _fail(error);
    }
    if (notify) notifyListeners();
  }

  /// Paketler açılışta alınamadıysa (mağazaya ulaşılamadı) yeniden dener.
  Future<void> reloadPlans() async {
    if (_isLoading) return;
    _isLoading = true;
    notifyListeners();
    try {
      _plans = await _billing.loadPlans();
    } catch (error) {
      _fail(error);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Ekrandaki hatayı kaldırır: kişi başka bir paket seçip yeniden
  /// deneyecek.
  void clearProblem() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  Future<bool> startPurchase(PlanOffer plan) async {
    if (_isLoading || showsSamplePlans) return false;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      if (!await _ensureSession()) return false;
      return await _billing.purchase(plan.product);
    } catch (error) {
      _fail(error);
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> restorePurchases() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      if (!await _ensureSession()) {
        _isLoading = false;
        notifyListeners();
        return;
      }
      await _billing.restore();
    } catch (error) {
      _fail(error);
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _handlePurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (!AppConfig.premiumProductIds.containsValue(purchase.productID)) {
        continue;
      }
      if (purchase.status == PurchaseStatus.pending) {
        _purchasePending = true;
        notifyListeners();
      } else if (purchase.status == PurchaseStatus.error) {
        _purchasePending = false;
        _fail(purchase.error?.message);
      } else if (purchase.status == PurchaseStatus.canceled) {
        _purchasePending = false;
        _errorMessage = null;
      } else if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        _purchasePending = false;
        _isVerifying = true;
        notifyListeners();
        try {
          final userId = _authUserId;
          final entitlement = await _entitlements.verifyPurchase(
            productId: purchase.productID,
            verificationData: purchase.verificationData.serverVerificationData,
            source: purchase.verificationData.source,
          );
          if (_authUserId == userId) {
            _apply(entitlement);
            _errorMessage = null;
            if (purchase.status == PurchaseStatus.purchased &&
                entitlement.isPremium) {
              _purchaseCompleted = true;
            }
          }
          if (purchase.pendingCompletePurchase) {
            await _billing.complete(purchase);
          }
        } catch (error) {
          // Sunucunun cevabı (durum kodu ve nedeni) geliştirirken görünsün.
          debugPrint('Satın alma doğrulanamadı: $error');
          _fail(error, verifying: true);
        } finally {
          _isVerifying = false;
        }
      }
    }
    _isLoading = false;
    notifyListeners();
  }

  void _apply(Entitlement entitlement) {
    _isPremium = entitlement.isPremium;
    _validUntil = entitlement.validUntil;
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _purchaseSubscription?.cancel();
    super.dispose();
  }
}
