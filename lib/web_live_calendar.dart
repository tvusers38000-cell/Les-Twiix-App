import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'live_calendar_event.dart';

void downloadLiveCalendar({required DateTime liveAt, required String title}) {
  final calendar = buildLiveCalendar(
    liveAt: liveAt,
    createdAt: DateTime.now(),
    title: title,
  );
  final payload = web.Blob(
    <JSAny>[calendar.toJS].toJS,
    web.BlobPropertyBag(type: 'text/calendar;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(payload);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = 'live-les-twiix.ics';
  web.document.body?.appendChild(link);
  try {
    link.click();
  } finally {
    link.remove();
    // Leave enough time for Safari to start consuming the download.
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
  }
}
