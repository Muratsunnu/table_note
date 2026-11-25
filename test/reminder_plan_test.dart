import 'package:flutter_test/flutter_test.dart';
import 'package:table_note/models/table_reminder.dart';
import 'package:table_note/utils/reminder_plan.dart';

TableReminder _reminder(
  ReminderRepeat repeat, {
  DateTime? date,
  int hour = 9,
  int minute = 0,
  String id = 't1',
}) => TableReminder(
  kind: 'table',
  tableId: id,
  date: date ?? DateTime(2026, 11, 26),
  hour: hour,
  minute: minute,
  message: 'Kirayı kontrol et',
  repeat: repeat,
);

/// Hatırlatma zamanlarının ve "açmazsan tekrar gelsin" kuralının hesabı.
void main() {
  test('bir kezlik hatırlatma: kendisi ve saat arayla 3 tekrar', () {
    final plan = planReminders([
      _reminder(ReminderRepeat.once),
    ], DateTime(2026, 11, 25, 20));

    expect(plan.map((p) => p.at), [
      DateTime(2026, 11, 26, 9),
      DateTime(2026, 11, 26, 10),
      DateTime(2026, 11, 26, 11),
      DateTime(2026, 11, 26, 12),
    ]);
    expect(plan.map((p) => p.followUp), [false, true, true, true]);
    expect(plan.map((p) => p.id).toSet(), hasLength(4));
  });

  test('zamanı geçmiş hatırlatma ve tekrarları plana girmez', () {
    // Uygulama 9.30'da açıldı: 9.00'daki hatırlatma görülmüş sayılır.
    final plan = planReminders([
      _reminder(ReminderRepeat.once),
    ], DateTime(2026, 11, 26, 9, 30));
    expect(plan, isEmpty);
  });

  test('tekrarlar gece susar, kullanıcının seçtiği saat yine çalar', () {
    final plan = planReminders([
      _reminder(ReminderRepeat.once, hour: 22),
    ], DateTime(2026, 11, 25));
    expect(plan.map((p) => p.at), [DateTime(2026, 11, 26, 22)]);
  });

  test('günlük: bugünün saati geçtiyse yarından başlar', () {
    final plan = planReminders([
      _reminder(ReminderRepeat.daily, date: DateTime(2026, 11, 1)),
    ], DateTime(2026, 11, 26, 10));
    final mains = plan.where((p) => !p.followUp).map((p) => p.at);
    expect(mains, [
      DateTime(2026, 11, 27, 9),
      DateTime(2026, 11, 28, 9),
      DateTime(2026, 11, 29, 9),
      DateTime(2026, 11, 30, 9),
    ]);
  });

  test('haftalık: ilk günün hafta günü korunur', () {
    // 26 Kasım 2026 perşembe.
    final mains = reminderOccurrences(
      _reminder(ReminderRepeat.weekly),
      DateTime(2026, 12, 4),
    ).take(2);
    expect(mains, [DateTime(2026, 12, 10, 9), DateTime(2026, 12, 17, 9)]);
    expect(mains.every((d) => d.weekday == DateTime.thursday), isTrue);
  });

  test('aylık: 31\'inde kurulan kısa ayda ayın son gününe düşer', () {
    final mains = reminderOccurrences(
      _reminder(ReminderRepeat.monthly, date: DateTime(2027, 1, 31)),
      DateTime(2027, 1, 1),
    ).take(4);
    expect(mains, [
      DateTime(2027, 1, 31, 9),
      DateTime(2027, 2, 28, 9),
      DateTime(2027, 3, 31, 9),
      DateTime(2027, 4, 30, 9),
    ]);
  });

  test('plan telefonun sınırını aşmaz ve zamana göre sıralıdır', () {
    final plan = planReminders([
      for (var i = 0; i < 10; i++)
        _reminder(ReminderRepeat.daily, id: 't$i', hour: 8 + i),
    ], DateTime(2026, 11, 25));
    expect(plan, hasLength(reminderPlanLimit));
    for (var i = 1; i < plan.length; i++) {
      expect(plan[i].at.isBefore(plan[i - 1].at), isFalse);
    }
  });

  test('kayıt bozuksa okunmaz, sağlamsa aynen geri gelir', () {
    final reminder = _reminder(ReminderRepeat.monthly);
    final back = TableReminder.fromJson(reminder.toJson())!;
    expect(back.key, reminder.key);
    expect(back.first, reminder.first);
    expect(back.repeat, ReminderRepeat.monthly);
    expect(TableReminder.fromJson({'kind': 'table', 'hour': 30}), isNull);
  });
}
