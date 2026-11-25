import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_note/models/plan_offer.dart';
import 'package:table_note/models/tabel_model.dart';
import 'package:table_note/models/table_reminder.dart';
import 'package:table_note/providers/auth_provider.dart';
import 'package:table_note/providers/locale_provider.dart';
import 'package:table_note/providers/subscription_provider.dart';
import 'package:table_note/providers/table_provider.dart';
import 'package:table_note/providers/tally_provider.dart';
import 'package:table_note/providers/theme_provider.dart';
import 'package:table_note/services/billing_service.dart';
import 'package:table_note/services/home_widget_service.dart';
import 'package:table_note/services/reminder_service.dart';

class _EmptyStore implements BillingService {
  @override
  Stream<List<PurchaseDetails>> get purchases => const Stream.empty();
  @override
  Future<List<PlanOffer>> loadPlans() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGateway implements ReminderGateway {
  List<ReminderNotification>? scheduled;
  String? channel;
  String? launch;

  @override
  Future<void> initialize(void Function(String payload) onOpen) async {}
  @override
  Future<String?> launchPayload() async => launch;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> openSettings() async {}
  @override
  Future<void> replaceAll(
    List<ReminderNotification> notifications, {
    required String channelName,
  }) async {
    scheduled = notifications;
    channel = channelName;
  }
}

/// Ana ekran widget'ı bağlantıları masaüstünde dinlenmez; testte eklenti
/// yokken de tablo açma yolu aynı kalır.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

/// Kurulan hatırlatmanın telefona doğru bildirimlerle gitmesi.
void main() {
  late TableProvider tables;
  late TallyProvider tallies;
  late SubscriptionProvider subscription;
  late HomeWidgetService widgets;
  late ReminderService service;
  late _FakeGateway gateway;

  Future<void> setUpService(WidgetTester tester, {String? launch}) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      tables = TableProvider();
      tallies = TallyProvider();
      while (tables.isLoading || tallies.isLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await tables.createTable('Krediler', [
        ColumnModel(name: 'banka'),
      ], isPremium: true);
      final auth = AuthProvider();
      addTearDown(auth.dispose);
      subscription = SubscriptionProvider(auth, billing: _EmptyStore());
      final locale = LocaleProvider(initial: const Locale('tr'));
      final theme = await ThemeProvider.load();
      widgets = HomeWidgetService(tables, tallies, locale, theme);
      gateway = _FakeGateway()..launch = launch;
      service = ReminderService(
        tables: tables,
        tallies: tallies,
        subscription: subscription,
        locale: locale,
        widgets: widgets,
        gateway: gateway,
        clock: () => DateTime(2026, 11, 25, 20),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    addTearDown(() {
      service.dispose();
      widgets.dispose();
      subscription.dispose();
      tables.dispose();
      tallies.dispose();
    });
  }

  TableReminder reminder() => TableReminder(
    kind: 'table',
    tableId: tables.tables.single.id,
    date: DateTime(2026, 11, 26),
    hour: 9,
    minute: 0,
    message: 'Taksiti öde',
    repeat: ReminderRepeat.once,
  );

  testWidgets('kurulan hatırlatma tablo adıyla ve tekrarlarıyla gider', (
    tester,
  ) async {
    await setUpService(tester);
    expect(gateway.scheduled, isEmpty);

    await tester.runAsync(() async {
      await service.save(reminder());
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    expect(gateway.scheduled, hasLength(4));
    final first = gateway.scheduled!.first;
    expect(first.title, 'Krediler');
    expect(first.body, 'Taksiti öde');
    expect(first.at, DateTime(2026, 11, 26, 9));
    expect(Uri.parse(first.payload).queryParameters['kind'], 'table');
    expect(gateway.channel, 'Hatırlatmalar');
    expect(service.reminderFor('table', tables.tables.single.id), isNotNull);
  }, variant: _desktop);

  testWidgets('Premium bitince bildirimler durur, kayıt silinmez', (
    tester,
  ) async {
    await setUpService(tester);
    await tester.runAsync(() async {
      await service.save(reminder());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      subscription.setDebugFreeUser(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    expect(gateway.scheduled, isEmpty);
    expect(service.reminderFor('table', tables.tables.single.id), isNotNull);
  }, variant: _desktop);

  testWidgets('silinen hatırlatma ve silinen tablo bildirim kurmaz', (
    tester,
  ) async {
    await setUpService(tester);
    await tester.runAsync(() async {
      await service.save(reminder());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await service.remove('table', tables.tables.single.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(gateway.scheduled, isEmpty);

    await tester.runAsync(() async {
      await service.save(reminder());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tables.deleteTable(0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(gateway.scheduled, isEmpty);
  }, variant: _desktop);

  testWidgets('bildirime dokunarak açılan uygulama o tabloya gider', (
    tester,
  ) async {
    await setUpService(
      tester,
      launch: 'com.muratstudio.tablenote://widget/open?kind=table&id=abc',
    );
    expect(widgets.pending?.tableId, 'abc');
    expect(widgets.pending?.kind, 'table');
  }, variant: _desktop);
}
