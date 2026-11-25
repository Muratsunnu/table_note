import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/table_reminder.dart';
import '../providers/table_provider.dart';
import '../providers/tally_provider.dart';
import '../services/reminder_service.dart';

/// Bir tablonun hatırlatmasını kurma kâğıdı: bildirimde yazacak metin,
/// tekrar, tarih ve saat. Klavye açıkken de kaydırmadan sığacak kadar sıkı.
class TableReminderSheet extends StatefulWidget {
  const TableReminderSheet({
    super.key,
    required this.kind,
    required this.tableId,
  });

  final String kind;
  final String tableId;

  static Future<void> show(
    BuildContext context, {
    required String kind,
    required String tableId,
  }) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => TableReminderSheet(kind: kind, tableId: tableId),
  );

  @override
  State<TableReminderSheet> createState() => _TableReminderSheetState();
}

class _TableReminderSheetState extends State<TableReminderSheet> {
  final _message = TextEditingController();
  final _messageFocus = FocusNode();
  TableReminder? _existing;
  late DateTime _date;
  late TimeOfDay _time;
  late ReminderRepeat _repeat;
  bool _prepared = false;
  bool _showMessageError = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_prepared) return;
    _prepared = true;
    _existing = context.read<ReminderService>().reminderFor(
      widget.kind,
      widget.tableId,
    );
    final existing = _existing;
    final now = DateTime.now();
    // Yeni hatırlatma bir sonraki tam saatte başlar.
    final next = DateTime(now.year, now.month, now.day, now.hour + 1);
    _message.text = existing?.message ?? _defaultMessage();
    _date = existing?.date ?? DateUtils.dateOnly(next);
    _time = existing == null
        ? TimeOfDay(hour: next.hour, minute: 0)
        : TimeOfDay(hour: existing.hour, minute: existing.minute);
    _repeat = existing?.repeat ?? ReminderRepeat.daily;
  }

  /// "Kira Takibi tablonu doldurmayı unutma." Kullanıcı isterse değiştirir.
  String _defaultMessage() {
    final loc = AppLocalizations.of(context);
    if (widget.kind == 'tally') {
      final name = context
          .read<TallyProvider>()
          .tables
          .where((tally) => tally.id == widget.tableId)
          .firstOrNull
          ?.tableName;
      return name == null ? '' : loc.reminderDefaultTally(name);
    }
    final name = context
        .read<TableProvider>()
        .tables
        .where((table) => table.id == widget.tableId)
        .firstOrNull
        ?.tableName;
    return name == null ? '' : loc.reminderDefaultTable(name);
  }

  @override
  void dispose() {
    _message.dispose();
    _messageFocus.dispose();
    super.dispose();
  }

  TableReminder get _draft => TableReminder(
    kind: widget.kind,
    tableId: widget.tableId,
    date: _date,
    hour: _time.hour,
    minute: _time.minute,
    message: _message.text.trim(),
    repeat: _repeat,
  );

  /// Bir kez çalacak hatırlatma geçmişte kalamaz; tekrarlılar bir sonraki
  /// günden devam eder.
  bool get _inPast =>
      _repeat == ReminderRepeat.once && !_draft.first.isAfter(DateTime.now());

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(today) ? today : _date,
      firstDate: today,
      lastDate: DateTime(today.year + 5, 12, 31),
    );
    if (picked != null) setState(() => _date = picked);
  }

  void _setMoment(DateTime moment) => setState(() {
    _date = DateUtils.dateOnly(moment);
    _time = TimeOfDay(hour: moment.hour, minute: moment.minute);
  });

  void _inOneHour() {
    final now = DateTime.now();
    _setMoment(
      DateTime(now.year, now.month, now.day, now.hour + 1, now.minute),
    );
  }

  void _tomorrowNine() {
    final now = DateTime.now();
    _setMoment(DateTime(now.year, now.month, now.day + 1, 9));
  }

  /// Kaydet hep basılabilir: teknik olmayan kullanıcı gri düğmeyi bozuk
  /// sanar. Eksik varsa düğme ne yapılacağını gösterir.
  Future<void> _save() async {
    if (_message.text.trim().isEmpty) {
      setState(() => _showMessageError = true);
      _messageFocus.requestFocus();
      return;
    }
    if (_inPast) return;
    final loc = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await context.read<ReminderService>().save(_draft);
    if (!mounted) return;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(loc.reminderSaved)));
  }

  Future<void> _delete() async {
    final loc = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await context.read<ReminderService>().remove(widget.kind, widget.tableId);
    if (!mounted) return;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(loc.reminderDeleted)));
  }

  String _repeatLabel(AppLocalizations loc, ReminderRepeat repeat) =>
      switch (repeat) {
        ReminderRepeat.once => loc.reminderOnce,
        ReminderRepeat.daily => loc.reminderDaily,
        ReminderRepeat.weekly => loc.reminderWeekly,
        ReminderRepeat.monthly => loc.reminderMonthly,
      };

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final line = theme.dividerTheme.color ?? colors.outlineVariant;
    final dark = theme.brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            loc.reminderTitle,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('reminder-message'),
            controller: _message,
            focusNode: _messageFocus,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: loc.reminderMessage,
              hintText: loc.reminderMessageHint,
              errorText: _showMessageError ? loc.reminderMessageRequired : null,
            ),
            onChanged: (_) {
              if (_showMessageError) setState(() => _showMessageError = false);
            },
          ),
          const SizedBox(height: 4),
          // Dört seçenek tek satırda eşit bölmeler; ızgaraya göre yer kazanır.
          SegmentedButton<ReminderRepeat>(
            key: const ValueKey('reminder-repeat'),
            showSelectedIcon: false,
            segments: [
              for (final repeat in ReminderRepeat.values)
                ButtonSegment(
                  value: repeat,
                  // Büyük yazı ayarlı telefonda kesilmek yerine biraz küçülür.
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _repeatLabel(loc, repeat),
                      key: ValueKey('reminder-repeat-${repeat.name}'),
                      maxLines: 1,
                    ),
                  ),
                ),
            ],
            selected: {_repeat},
            onSelectionChanged: (value) =>
                setState(() => _repeat = value.first),
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 4),
              ),
              textStyle: WidgetStatePropertyAll(
                theme.textTheme.labelLarge?.copyWith(fontSize: 13),
              ),
              side: WidgetStatePropertyAll(BorderSide(color: line)),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? colors.primary
                    : colors.surface,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? colors.onPrimary
                    : colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Tarih ve saat tek kartta; günlükte yalnızca saat kalır.
          Container(
            height: 56,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                if (_repeat != ReminderRepeat.daily) ...[
                  Expanded(
                    child: _MomentPart(
                      key: const ValueKey('reminder-date'),
                      icon: Icons.event_rounded,
                      label: _repeat == ReminderRepeat.once
                          ? loc.reminderDate
                          : loc.reminderFirstDay,
                      value: material.formatMediumDate(_date),
                      onTap: _pickDate,
                    ),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: line),
                ],
                Expanded(
                  child: _MomentPart(
                    key: const ValueKey('reminder-time'),
                    icon: Icons.schedule_rounded,
                    label: loc.reminderTime,
                    value: material.formatTimeOfDay(
                      _time,
                      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                        context,
                      ),
                    ),
                    onTap: _pickTime,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _QuickPick(
                key: const ValueKey('reminder-in-one-hour'),
                label: loc.reminderInOneHour,
                dark: dark,
                onTap: _inOneHour,
              ),
              _QuickPick(
                key: const ValueKey('reminder-tomorrow'),
                label: loc.reminderTomorrowNine,
                dark: dark,
                onTap: _tomorrowNine,
              ),
            ],
          ),
          if (_inPast)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                loc.reminderPast,
                style: TextStyle(color: colors.error),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.repeat_rounded, size: 16, color: colors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  loc.reminderFollowUpNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('reminder-save'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: _save,
            child: Text(loc.save),
          ),
          if (_existing != null)
            TextButton(
              key: const ValueKey('reminder-delete'),
              style: TextButton.styleFrom(foregroundColor: colors.error),
              onPressed: _delete,
              child: Text(loc.reminderDelete),
            ),
        ],
      ),
    );
  }
}

/// Tarih/saat kartının dokunulabilir yarısı.
class _MomentPart extends StatelessWidget {
  const _MomentPart({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: muted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: muted),
                  ),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tekerlekli seçiciyle uğraşmadan tek dokunuşta zaman seçen küçük hap.
class _QuickPick extends StatelessWidget {
  const _QuickPick({
    super.key,
    required this.label,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: primary.withValues(alpha: dark ? 0.16 : 0.08),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: primary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
