import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_localizations.dart';
import '../models/table_reminder.dart';
import '../providers/locale_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/table_provider.dart';
import '../providers/tally_provider.dart';
import '../utils/reminder_plan.dart';
import 'home_widget_service.dart';
import 'storage_service.dart';

/// Kurulacak tek bir bildirim.
class ReminderNotification {
  const ReminderNotification({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
    required this.payload,
  });

  final int id;
  final DateTime at;
  final String title;
  final String body;
  final String payload;
}

/// Telefonun bildirim sistemiyle konuşan katman; testlerde sahtesi verilir.
abstract class ReminderGateway {
  Future<void> initialize(void Function(String payload) onOpen);

  /// Uygulama bir bildirime dokunularak açıldıysa o bildirimin yükü.
  Future<String?> launchPayload();

  /// İzin daha önce verilmişse soru sorulmadan true döner.
  Future<bool> requestPermission();

  Future<void> openSettings();

  /// Bekleyen bütün hatırlatmaları siler, verilenleri kurar. Bildirim
  /// çekmecesinde duranlara dokunmaz.
  Future<void> replaceAll(
    List<ReminderNotification> notifications, {
    required String channelName,
  });
}

class LocalReminderGateway implements ReminderGateway {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _channelId = 'table_reminders';

  @override
  Future<void> initialize(void Function(String payload) onOpen) async {
    await _guard(
      () => _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_reminder'),
          // İzin açılışta değil, kullanıcı zile ilk dokunduğunda istenir.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null) onOpen(payload);
        },
      ),
    );
  }

  @override
  Future<String?> launchPayload() async {
    final details = await _guard(_plugin.getNotificationAppLaunchDetails);
    if (details?.didNotificationLaunchApp != true) return null;
    return details?.notificationResponse?.payload;
  }

  @override
  Future<bool> requestPermission() async {
    final granted = await _guard(() async {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: false, sound: true);
      }
      return _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    });
    return granted ?? false;
  }

  @override
  Future<void> openSettings() async {
    await _guard(() async {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.openAppNotificationSettings();
      }
      return _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.openAppNotificationSettings();
    });
  }

  @override
  Future<void> replaceAll(
    List<ReminderNotification> notifications, {
    required String channelName,
  }) async {
    await _guard(_plugin.cancelAllPendingNotifications);
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        channelName,
        importance: Importance.high,
        priority: Priority.high,
        // Açılan bildirimde ızgara simgesi uygulamanın mavisine boyanır.
        color: const Color(0xFF2563EB),
      ),
      iOS: const DarwinNotificationDetails(threadIdentifier: _channelId),
    );
    for (final notification in notifications) {
      await _guard(
        () => _plugin.zonedSchedule(
          id: notification.id,
          title: notification.title,
          body: notification.body,
          payload: notification.payload,
          // Plan her açılışta yerel saatten yeniden kurulduğu için anın
          // UTC karşılığı yeterli; saat dilimi veritabanı gerekmez.
          scheduledDate: tz.TZDateTime.from(notification.at, tz.UTC),
          notificationDetails: details,
          // Tam saat izni Android 14'te ayrıca istenir; birkaç dakikalık
          // sapma bir hatırlatma için sorun değil.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        ),
      );
    }
  }

  /// Eklentisi olmayan ortamda (testler, masaüstü) ya da telefonun reddettiği
  /// bir çağrıda hatırlatma sessizce devre dışı kalır; bildirim katmanındaki
  /// hiçbir hata uygulamayı durdurmaz.
  Future<T?> _guard<T>(Future<T?> Function() action) async {
    try {
      return await action();
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Hatırlatma işlemi başarısız: ${error.code}');
      return null;
    } catch (error) {
      // Eklentinin platform tarafı kaydedilmemişse (testler) LateError gelir.
      debugPrint('Hatırlatma kullanılamıyor: $error');
      return null;
    }
  }
}

/// Tablolara kurulan hatırlatmalar. Yalnızca Premium'da çalar; Premium
/// biterse kayıtlar silinmez, yalnızca bildirimler durur.
class ReminderService extends ChangeNotifier with WidgetsBindingObserver {
  ReminderService({
    required this.tables,
    required this.tallies,
    required this.subscription,
    required this.locale,
    required this.widgets,
    ReminderGateway? gateway,
    DateTime Function()? clock,
  }) : gateway = gateway ?? LocalReminderGateway(),
       _clock = clock ?? DateTime.now {
    for (final source in _sources) {
      source.addListener(_queueSync);
    }
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  final TableProvider tables;
  final TallyProvider tallies;
  final SubscriptionProvider subscription;
  final LocaleProvider locale;
  final HomeWidgetService widgets;
  final ReminderGateway gateway;
  final DateTime Function() _clock;

  Map<String, TableReminder> _reminders = {};
  bool _loaded = false;
  bool _syncQueued = false;
  bool _syncing = false;
  bool _syncAgain = false;
  bool _disposed = false;
  String? _lastSignature;

  List<Listenable> get _sources => [tables, tallies, subscription, locale];

  TableReminder? reminderFor(String kind, String tableId) =>
      _reminders[TableReminder.keyFor(kind, tableId)];

  Future<void> _load() async {
    _reminders = await StorageService.loadTableReminders();
    await gateway.initialize(_open);
    final payload = await gateway.launchPayload();
    if (_disposed) return;
    _loaded = true;
    if (payload != null) _open(payload);
    notifyListeners();
    _queueSync();
  }

  Future<bool> requestPermission() => gateway.requestPermission();

  Future<void> openSettings() => gateway.openSettings();

  Future<void> save(TableReminder reminder) async {
    _reminders = {..._reminders, reminder.key: reminder};
    notifyListeners();
    await StorageService.saveTableReminders(_reminders);
    _queueSync();
  }

  Future<void> remove(String kind, String tableId) async {
    final key = TableReminder.keyFor(kind, tableId);
    if (!_reminders.containsKey(key)) return;
    _reminders = {..._reminders}..remove(key);
    notifyListeners();
    await StorageService.saveTableReminders(_reminders);
    _queueSync();
  }

  void _open(String payload) {
    final uri = Uri.tryParse(payload);
    if (uri != null && !_disposed) widgets.openLink(uri);
  }

  /// Aynı karede gelen değişiklikler tek kurulumda birleşir.
  void _queueSync() {
    if (_syncQueued || _disposed) return;
    _syncQueued = true;
    scheduleMicrotask(() {
      _syncQueued = false;
      sync();
    });
  }

  /// Bildirim planını baştan kurar. Uygulamanın açık olduğu her an
  /// kullanıcının geçmiş hatırlatmaları görmüş sayılmasına dayanır.
  @visibleForTesting
  Future<void> sync() async {
    if (_disposed || !_loaded || tables.isLoading || tallies.isLoading) return;
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    _syncing = true;
    try {
      final names = <String, String>{
        for (final table in tables.tables)
          TableReminder.keyFor('table', table.id): table.tableName,
        for (final tally in tallies.tables)
          TableReminder.keyFor('tally', tally.id): tally.tableName,
      };
      final active = subscription.isPremium
          ? _reminders.values.where((r) => names.containsKey(r.key))
          : const <TableReminder>[];
      final loc = AppLocalizations(locale.locale);
      final notifications = [
        for (final planned in planReminders(active, _clock()))
          ReminderNotification(
            id: planned.id,
            at: planned.at,
            title: names[planned.reminder.key]!,
            body: planned.reminder.message,
            payload: Uri(
              scheme: 'com.muratstudio.tablenote',
              host: 'widget',
              path: '/open',
              queryParameters: {
                'kind': planned.reminder.kind,
                'id': planned.reminder.tableId,
              },
            ).toString(),
          ),
      ];
      // Tablodaki her düzenleme buraya gelir; plan değişmediyse telefona
      // tek bir çağrı bile gitmez.
      final signature = [
        loc.reminderChannel,
        for (final n in notifications) '${n.id}|${n.title}|${n.body}',
      ].join('\n');
      if (signature == _lastSignature) return;
      await gateway.replaceAll(notifications, channelName: loc.reminderChannel);
      _lastSignature = signature;
    } finally {
      _syncing = false;
      if (_syncAgain) {
        _syncAgain = false;
        _queueSync();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _queueSync();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    for (final source in _sources) {
      source.removeListener(_queueSync);
    }
    super.dispose();
  }
}
