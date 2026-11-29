import 'dart:convert';

import '../lib/live_calendar_event.dart';

void main() {
  final output = buildLiveCalendar(
    liveAt: DateTime.parse('2026-12-04T20:30:00+01:00'),
    createdAt: DateTime.utc(2026, 11, 29, 17),
    title:
        'Soirée, Twiix; test\nDTSTART:ignore ${List.filled(100, 'é').join()}',
  );
  final unfolded = output.replaceAll('\r\n ', '');
  for (final expected in [
    'DTSTAMP:20261129T170000Z',
    'DTSTART:20261204T193000Z',
    'TRIGGER:-PT15M',
    r'SUMMARY:Soirée\, Twiix\; test\nDTSTART:ignore ',
  ]) {
    if (!unfolded.contains(expected))
      throw StateError('Champ absent : $expected');
  }
  if (output.split('\r\n').any((line) => utf8.encode(line).length > 75)) {
    throw StateError('Les lignes doivent respecter la limite iCalendar.');
  }
  if (RegExp(r'^DTSTART:', multiLine: true).allMatches(unfolded).length != 1) {
    throw StateError('Le titre ne peut pas ajouter un champ calendrier.');
  }
  print('Export calendrier : fuseau, rappel, texte et pliage vérifiés.');
}
