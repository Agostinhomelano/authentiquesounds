import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../auth/session.dart';
import 'lists.dart';

/// Ce que le membre a choisi. `muted` : les événements dont la cloche est
/// coupée.
typedef ReminderChoice = ({bool eve, bool morning, Set<String> muted});

/// Les rappels à venir : la veille à 18 h, et le jour même à 7 h. Plusieurs
/// événements le même jour ne font qu'un rappel.
List<Reminder> remindersOf(
  Iterable<SongList> lists,
  ReminderChoice choice,
  DateTime now,
) {
  final days = <DateTime, List<SongList>>{};
  for (final list in lists) {
    final date = list.date;
    if (!list.isActivity || date == null) continue;
    if (choice.muted.contains(list.id)) continue;
    (days[DateTime(date.year, date.month, date.day)] ??= []).add(list);
  }
  Reminder of(String when, DateTime at, DateTime until, List<SongList> events) {
    final one = events.length == 1 ? events.single : null;
    final songs = one?.works.length ?? 0;
    return (
      at: at,
      until: until,
      title: '$when : ${one?.title ?? '${events.length} événements'}',
      text: one == null
          ? events.map((event) => event.title).join(', ')
          : songs == 0
          ? 'Touche pour ouvrir l’événement.'
          : '$songs ${songs == 1 ? 'chant' : 'chants'} à revoir',
      route: one == null ? '/lists' : '/lists/${one.id}',
    );
  }

  final all = [
    for (final MapEntry(key: day, value: events) in days.entries) ...[
      if (choice.eve)
        of(
          'Demain',
          DateTime(day.year, day.month, day.day - 1, 18),
          day, // après minuit, « demain » serait faux
          events,
        ),
      if (choice.morning)
        of(
          'Aujourd’hui',
          DateTime(day.year, day.month, day.day, 7),
          DateTime(day.year, day.month, day.day, 20),
          events,
        ),
    ],
  ];
  return all.where((reminder) => reminder.at.isAfter(now)).toList()
    ..sort((a, b) => a.at.compareTo(b.at));
}

/// Tient les rappels du téléphone à jour : c'est lui qui les affiche, même sans
/// Internet et application fermée.
class RemindersController extends Notifier<ReminderChoice> {
  static const _eve = 'remind_eve';
  static const _morning = 'remind_morning';
  static const _muted = 'reminders-muted';

  AppDatabase get _db => ref.read(databaseProvider);
  bool _ready = false;

  @override
  ReminderChoice build() {
    _ready = false;
    if (ref.watch(deviceProvider).canStore) {
      ref
        ..listen(listsProvider, (_, _) => _plan())
        ..listen(sessionProvider.select((s) => s.ready), (_, _) => _plan());
      Future.microtask(_load);
    }
    return (eve: true, morning: true, muted: const {});
  }

  Future<void> _load() async {
    final rows = {
      for (final row in await _db.select(_db.settings).get())
        row.name: row.value,
    };
    final muted = await _db.readSheet(_muted);
    if (!ref.mounted) return;
    state = (
      eve: rows[_eve] != 0,
      morning: rows[_morning] != 0,
      muted: {if (muted != null) ...(jsonDecode(muted) as List).cast<String>()},
    );
    _ready = true;
    await _plan();
  }

  Future<void> _plan() async {
    if (!_ready || !ref.mounted) return;
    // Avant de savoir qui est là, on ne touche à rien. Sans compte, tout part.
    final session = ref.read(sessionProvider);
    if (!session.ready) return;
    final lists = session.member == null
        ? const <SongList>[]
        : ref.read(listsProvider).value;
    if (lists == null) return;
    try {
      await ref
          .read(deviceProvider)
          .remind(remindersOf(lists, state, DateTime.now()));
    } on PlatformException {
      // Les rappels sont un plus : l'application continue sans eux.
    }
  }

  Future<void> _set(String name, bool on) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingRow(name: name, value: on ? 1 : 0));

  Future<void> setEve(bool on) async {
    state = (eve: on, morning: state.morning, muted: state.muted);
    await _set(_eve, on);
    await _allowed(on);
  }

  Future<void> setMorning(bool on) async {
    state = (eve: state.eve, morning: on, muted: state.muted);
    await _set(_morning, on);
    await _allowed(on);
  }

  Future<void> mute(String event, bool muted) async {
    final all = {...state.muted};
    muted ? all.add(event) : all.remove(event);
    state = (eve: state.eve, morning: state.morning, muted: all);
    await _db.keepSheet(_muted, jsonEncode([...all]));
    await _allowed(!muted);
  }

  Future<void> _allowed(bool wanted) async {
    if (wanted) await ask();
    await _plan();
  }

  /// Android demande l'accord du membre, sur les téléphones récents.
  Future<void> ask() async {
    try {
      if (ref.mounted) await ref.read(deviceProvider).allowReminders();
    } on PlatformException {
      // Même raison.
    }
  }
}

final remindersProvider = NotifierProvider<RemindersController, ReminderChoice>(
  RemindersController.new,
);
