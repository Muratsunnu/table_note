import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_note/l10n/app_localizations.dart';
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
import 'package:table_note/theme/app_theme.dart';
import 'package:table_note/widgets/table_reminder_sheet.dart';

class _EmptyStore implements BillingService {
  @override
  Stream<List<PurchaseDetails>> get purchases => const Stream.empty();
  @override
  Future<List<PlanOffer>> loadPlans() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SilentGateway implements ReminderGateway {
  @override
  Future<void> initialize(void Function(String payload) onOpen) async {}
  @override
  Future<String?> launchPayload() async => null;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> openSettings() async {}
  @override
  Future<void> replaceAll(
    List<ReminderNotification> notifications, {
    required String channelName,
  }) async {}
}

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

/// Hatırlatma kâğıdı: dar telefonda sığar, hazır mesajla açılır.
void main() {
  late TableProvider tables;
  late ReminderService reminders;

  Future<void> open(WidgetTester tester, {bool dark = false}) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late TallyProvider tallies;
    late SubscriptionProvider subscription;
    late HomeWidgetService widgets;
    late LocaleProvider locale;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      tables = TableProvider();
      tallies = TallyProvider();
      while (tables.isLoading || tallies.isLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await tables.createTable('Kira Takibi', [
        ColumnModel(name: 'ay'),
      ], isPremium: true);
      final auth = AuthProvider();
      addTearDown(auth.dispose);
      subscription = SubscriptionProvider(auth, billing: _EmptyStore());
      locale = LocaleProvider(initial: const Locale('tr'));
      widgets = HomeWidgetService(
        tables,
        tallies,
        locale,
        await ThemeProvider.load(),
      );
      reminders = ReminderService(
        tables: tables,
        tallies: tallies,
        subscription: subscription,
        locale: locale,
        widgets: widgets,
        gateway: _SilentGateway(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    addTearDown(() {
      reminders.dispose();
      widgets.dispose();
      subscription.dispose();
      tables.dispose();
      tallies.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: tables),
          ChangeNotifierProvider.value(value: tallies),
          ChangeNotifierProvider.value(value: reminders),
        ],
        child: MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr'), Locale('en')],
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: dark ? AppTheme.darkTheme : AppTheme.theme,
          home: Scaffold(
            body: TableReminderSheet(
              kind: 'table',
              tableId: tables.tables.single.id,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String message(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const ValueKey('reminder-message')))
      .controller!
      .text;

  testWidgets('tablo adıyla hazır mesaj gelir, dar ekranda taşmaz', (
    tester,
  ) async {
    await open(tester);
    expect(message(tester), 'Kira Takibi tablonu doldurmayı unutma.');
    // Dört tekrar seçeneği tek satırda görünür.
    for (final repeat in ReminderRepeat.values) {
      expect(
        find.byKey(ValueKey('reminder-repeat-${repeat.name}')),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('koyu temada da taşmaz', (tester) async {
    await open(tester, dark: true);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('günlükte tarih gizlenir, hızlı seçim yarına kurar', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('reminder-repeat-daily')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reminder-date')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('reminder-repeat-once')));
    await tester.tap(find.byKey(const ValueKey('reminder-tomorrow')));
    await tester.pumpAndSettle();
    expect(find.text('09:00'), findsOneWidget);
  }, variant: _desktop);

  testWidgets('mesaj boşken Kaydet kutuyu gösterir, kaydetmez', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('reminder-message')), '');
    await tester.tap(find.byKey(const ValueKey('reminder-save')));
    await tester.pumpAndSettle();

    expect(find.text('Önce hatırlatma metni yaz.'), findsOneWidget);
    expect(reminders.reminderFor('table', tables.tables.single.id), isNull);
  }, variant: _desktop);
}
