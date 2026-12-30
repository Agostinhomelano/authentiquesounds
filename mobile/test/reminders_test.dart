import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/features/lists/list_sheets.dart';
import 'package:authentic_sounds/features/lists/lists.dart';
import 'package:authentic_sounds/features/lists/reminders.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Map<String, dynamic> event(
  String id,
  String title,
  DateTime? date, {
  List<String> works = const ['w1', 'w2'],
  String kind = 'ACTIVITY',
}) => {
  'id': id,
  'kind': kind,
  'title': title,
  'date': date == null ? null : dayCode(date),
  'is_shared': false,
  'owner': 'Esther Kabongo',
  'mine': true,
  'works': works,
};

void main() {
  setUpAll(loadFonts);

  const all = (eve: true, morning: true, muted: <String>{});

  test('la veille à 18 h et le matin à 7 h', () {
    final lists = [
      SongList(event('a', 'Concert', DateTime(2027, 1, 3))),
      SongList(event('b', 'Sans date', null)),
      SongList(event('c', 'Passé', DateTime(2026, 12, 1))),
      SongList(event('p', 'Playlist', null, kind: 'PLAYLIST')),
    ];
    final now = DateTime(2026, 12, 29, 10);
    final [eve, morning] = remindersOf(lists, all, now);
    expect(eve.at, DateTime(2027, 1, 2, 18));
    expect(eve.until, DateTime(2027, 1, 3));
    expect(eve.title, 'Demain : Concert');
    expect(eve.text, '2 chants à revoir');
    expect(eve.route, '/lists/a');
    expect(morning.at, DateTime(2027, 1, 3, 7));
    expect(morning.title, 'Aujourd’hui : Concert');
    // Trop tard pour la veille : il reste le matin.
    final late = remindersOf(lists, all, DateTime(2027, 1, 2, 19));
    expect(late.single.at, morning.at);
    expect(
      remindersOf(lists, (eve: true, morning: false, muted: const {}), now),
      hasLength(1),
    );
    expect(
      remindersOf(lists, (eve: true, morning: true, muted: const {'a'}), now),
      isEmpty,
    );
  });

  test('deux événements le même jour : un seul rappel', () {
    final day = DateTime(2027, 1, 1);
    final [eve, _] = remindersOf(
      [
        SongList(event('a', 'Culte', day)),
        SongList(event('b', 'Répétition', day)),
      ],
      all,
      DateTime(2026, 12, 29),
    );
    expect(eve.at, DateTime(2026, 12, 31, 18));
    expect(eve.title, 'Demain : 2 événements');
    expect(eve.text, 'Culte, Répétition');
    expect(eve.route, '/lists');
  });

  testWidgets('la cloche, les réglages, le toucher, la déconnexion', (
    tester,
  ) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 10);
    final server = FakeServer({
      'GET works/changes/': (_) => (200, changes([song(), song(id: 'w2')])),
      'GET categories/': (_) => (200, <Object>[]),
      'GET me/': (_) => (200, member()),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'POST auth/logout/': (_) => (200, null),
      'GET lists/': (_) => (200, [event('a', 'Concert de Noël', day)]),
      'GET lyrics/mine/': (_) =>
          (200, {'copies': <Object>[], 'editable': <String>[]}),
    });
    final folder = temporaryFolder();
    final device = FakeDevice(Directory('${folder.path}/kept')..createSync())
      ..touched = '/lists/a';
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        'refresh_token': 'r',
        'member': jsonEncode(member()),
      }),
      device: device,
    );
    // L'application s'est ouverte en touchant un rappel.
    expect(find.text('Concert de Noël'), findsWidgets);
    expect(find.byTooltip('Couper le rappel'), findsOneWidget);
    expect(device.asked, 1);
    expect(device.reminders, hasLength(2));
    await capture(tester, 'evenement-cloche');
    await tester.tap(find.byTooltip('Couper le rappel'));
    await tester.pumpAndSettle();
    expect(device.reminders, isEmpty);
    await tester.tap(find.byTooltip('Activer le rappel'));
    await tester.pumpAndSettle();
    expect(device.reminders, hasLength(2));
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();

    // Un autre rappel, application ouverte.
    device.touched = '/lists';
    device.onTouch!();
    await tester.pumpAndSettle();
    expect(find.text('Nouvel événement'), findsOneWidget);

    await tester.tap(find.byTooltip('Menu').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paramètres'));
    await tester.pumpAndSettle();
    final eve = find.widgetWithText(Row, 'La veille à 18 h');
    await tester.ensureVisible(eve);
    await tester.pumpAndSettle();
    await capture(tester, 'reglages-rappels');
    await tester.tap(find.descendant(of: eve, matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(device.reminders!.single.at.hour, 7);

    await tester.ensureVisible(find.text('Se déconnecter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Se déconnecter'));
    await tester.pumpAndSettle();
    expect(device.reminders, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
