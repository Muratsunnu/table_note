import '../models/table_reminder.dart';

/// Kullanıcı uygulamayı açmazsa hatırlatma bu kadar kez daha gelir.
const int reminderFollowUps = 3;
const Duration reminderFollowUpGap = Duration(hours: 1);

/// iOS bekleyen en fazla 64 bildirim tutar; biraz pay bırakılır. Uygulama
/// her açılışta planı yeniden kurduğu için uzaktaki tekrarlar sonra eklenir.
const int reminderPlanLimit = 60;

/// Her hatırlatmanın kaç tekrarı önceden kurulur.
const int reminderOccurrencesAhead = 4;

/// Tekrar hatırlatmalar gece bu saatler arasında susar. Kullanıcının kendi
/// seçtiği saat ne olursa olsun çalar.
bool isQuietHour(DateTime time) => time.hour >= 23 || time.hour < 7;

/// [from] anından sonraki hatırlatma zamanları, sırayla.
Iterable<DateTime> reminderOccurrences(
  TableReminder reminder,
  DateTime from,
) sync* {
  final first = reminder.first;
  if (reminder.repeat == ReminderRepeat.once) {
    if (first.isAfter(from)) yield first;
    return;
  }
  // Çok eski bir başlangıçta baştan saymamak için yaklaşık yerden başlanır;
  // bir adım geriden başlamak yaz saati kaymalarına karşı güvenlidir.
  var step = 0;
  if (from.isAfter(first)) {
    final days = from.difference(first).inDays;
    step = switch (reminder.repeat) {
      ReminderRepeat.daily => days - 1,
      ReminderRepeat.weekly => days ~/ 7 - 1,
      _ => (from.year - first.year) * 12 + from.month - first.month - 1,
    };
    if (step < 0) step = 0;
  }
  while (true) {
    final time = _occurrence(reminder, step++);
    if (time.isAfter(from)) yield time;
  }
}

DateTime _occurrence(TableReminder reminder, int step) {
  final first = reminder.first;
  switch (reminder.repeat) {
    case ReminderRepeat.daily:
    case ReminderRepeat.once:
      return DateTime(
        first.year,
        first.month,
        first.day + step,
        reminder.hour,
        reminder.minute,
      );
    case ReminderRepeat.weekly:
      return DateTime(
        first.year,
        first.month,
        first.day + step * 7,
        reminder.hour,
        reminder.minute,
      );
    case ReminderRepeat.monthly:
      // 31'inde kurulan hatırlatma kısa aylarda ayın son günü gelir.
      final month = DateTime(first.year, first.month + step);
      final lastDay = DateTime(month.year, month.month + 1, 0).day;
      final day = first.day > lastDay ? lastDay : first.day;
      return DateTime(
        month.year,
        month.month,
        day,
        reminder.hour,
        reminder.minute,
      );
  }
}

class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.at,
    required this.reminder,
    required this.followUp,
  });

  final int id;
  final DateTime at;
  final TableReminder reminder;
  final bool followUp;
}

/// Kurulacak bildirimlerin tamamı. Plan yalnızca uygulama açıkken kurulur;
/// zamanı geçmiş hatırlatmanın tekrarlarının plana girmemesi, kullanıcının
/// uygulamayı açıp onu görmüş sayılması demektir.
List<PlannedReminder> planReminders(
  Iterable<TableReminder> reminders,
  DateTime now,
) {
  final planned = <PlannedReminder>[];
  for (final reminder in reminders) {
    for (final at in reminderOccurrences(
      reminder,
      now,
    ).take(reminderOccurrencesAhead)) {
      planned.add(
        PlannedReminder(
          id: _notificationId(reminder.key, at),
          at: at,
          reminder: reminder,
          followUp: false,
        ),
      );
      for (var i = 1; i <= reminderFollowUps; i++) {
        final again = at.add(reminderFollowUpGap * i);
        if (isQuietHour(again)) continue;
        planned.add(
          PlannedReminder(
            id: _notificationId(reminder.key, again),
            at: again,
            reminder: reminder,
            followUp: true,
          ),
        );
      }
    }
  }
  planned.sort((a, b) => a.at.compareTo(b.at));
  return planned.take(reminderPlanLimit).toList();
}

/// Aynı hatırlatmanın aynı anı hep aynı numarayı alır (FNV-1a).
int _notificationId(String key, DateTime at) {
  var hash = 0x811c9dc5;
  for (final unit in '$key@${at.millisecondsSinceEpoch}'.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}
