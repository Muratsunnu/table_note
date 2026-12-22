/// Bir tabloya ya da çeteleye kurulan hatırlatma. Her tablonun en fazla bir
/// hatırlatması olur; yalnızca bu cihazda tutulur, kimseyle paylaşılmaz.
enum ReminderRepeat { once, daily, weekly, monthly }

class TableReminder {
  const TableReminder({
    required this.kind,
    required this.tableId,
    required this.date,
    required this.hour,
    required this.minute,
    required this.message,
    required this.repeat,
  });

  /// 'table' ya da 'tally'.
  final String kind;
  final String tableId;

  /// İlk hatırlatmanın günü. Haftalıkta haftanın gününü, aylıkta ayın
  /// gününü de bu belirler; günlükte yalnızca başlangıçtır.
  final DateTime date;
  final int hour;
  final int minute;
  final String message;
  final ReminderRepeat repeat;

  String get key => keyFor(kind, tableId);

  static String keyFor(String kind, String tableId) => '$kind:$tableId';

  /// İlk hatırlatmanın tam zamanı.
  DateTime get first => DateTime(date.year, date.month, date.day, hour, minute);

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'tableId': tableId,
    'date': DateTime(date.year, date.month, date.day).toIso8601String(),
    'hour': hour,
    'minute': minute,
    'message': message,
    'repeat': repeat.name,
  };

  static TableReminder? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = json['kind'];
    final tableId = json['tableId'];
    final date = DateTime.tryParse(json['date']?.toString() ?? '');
    final hour = json['hour'];
    final minute = json['minute'];
    final message = json['message'];
    final repeat = ReminderRepeat.values
        .where((value) => value.name == json['repeat'])
        .firstOrNull;
    if (kind is! String ||
        !{'table', 'tally'}.contains(kind) ||
        tableId is! String ||
        tableId.isEmpty ||
        date == null ||
        hour is! int ||
        hour < 0 ||
        hour > 23 ||
        minute is! int ||
        minute < 0 ||
        minute > 59 ||
        message is! String ||
        repeat == null) {
      return null;
    }
    return TableReminder(
      kind: kind,
      tableId: tableId,
      date: date,
      hour: hour,
      minute: minute,
      message: message,
      repeat: repeat,
    );
  }
}
