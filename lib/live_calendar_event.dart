import 'dart:convert';

String buildLiveCalendar({
  required DateTime liveAt,
  required DateTime createdAt,
  required String title,
}) {
  String utcStamp(DateTime time) =>
      time
          .toUtc()
          .toIso8601String()
          .split('.')
          .first
          .replaceAll(RegExp('[-:]'), '') +
      'Z';

  final escapedTitle = title
      .replaceAll(r'\', r'\\')
      .replaceAll(RegExp(r'\r\n|\n|\r'), r'\n')
      .replaceAll(',', r'\,')
      .replaceAll(';', r'\;');

  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Les Twiix//Rappels de live//FR',
    'CALSCALE:GREGORIAN',
    'BEGIN:VEVENT',
    'UID:live-${liveAt.millisecondsSinceEpoch}-${base64Url.encode(utf8.encode(title)).replaceAll("=", "")}@les-twiix',
    'DTSTAMP:${utcStamp(createdAt)}',
    'DTSTART:${utcStamp(liveAt)}',
    'SUMMARY:$escapedTitle',
    'BEGIN:VALARM',
    'TRIGGER:-PT15M',
    'ACTION:DISPLAY',
    'DESCRIPTION:Le live Les Twiix commence dans 15 minutes.',
    'END:VALARM',
    'END:VEVENT',
    'END:VCALENDAR',
  ];

  // iCalendar lines must fold on UTF-8 byte boundaries, never mid-character.
  String fold(String line) {
    final out = StringBuffer();
    var bytes = 0;
    for (final rune in line.runes) {
      final char = String.fromCharCode(rune);
      final length = utf8.encode(char).length;
      if (bytes + length > 75) {
        out.write('\r\n ');
        bytes = 1;
      }
      out.write(char);
      bytes += length;
    }
    return out.toString();
  }

  return '${lines.map(fold).join("\r\n")}\r\n';
}
