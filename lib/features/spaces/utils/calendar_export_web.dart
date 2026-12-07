/// Web implementation of [exportCalendarFile].
///
/// Creates a `text/calendar` Blob and triggers a browser download via an object
/// URL anchor. Reached only through `calendar_export.dart`'s conditional import.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:bonfire/features/spaces/utils/calendar_export.dart';
import 'package:web/web.dart' as web;

Future<CalendarExportResult> exportCalendarBytes(
  Uint8List bytes, {
  required String fileName,
}) async {
  final blob = web.Blob(
    [bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'text/calendar;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  try {
    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..download = fileName;
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
    // Keep the object URL alive long enough for the browser to read the Blob.
    Future<void>.delayed(
      const Duration(seconds: 30),
      () => web.URL.revokeObjectURL(url),
    );
    return const CalendarExportResult.downloaded();
  } catch (_) {
    web.URL.revokeObjectURL(url);
    return const CalendarExportResult.failed(
      'Could not download the calendar file.',
    );
  }
}
