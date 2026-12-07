/// Cross-platform `.ics` calendar file export.
///
/// Resolved via conditional import so callers never branch on platform:
///
/// * **Desktop (Windows / macOS / Linux)**: prompts for a destination via
///   `file_picker` and writes the UTF-8 bytes to disk with `dart:io`.
/// * **Mobile (iOS / Android)**: hands the UTF-8 bytes to the platform save /
///   export sheet (`FilePicker.platform.saveFile`), which is the sanctioned
///   sandbox-safe flow on both platforms.
/// * **Web**: constructs a `text/calendar;charset=utf-8` Blob and triggers a
///   browser download via an object URL anchor.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:bonfire/features/spaces/utils/calendar_export_web.dart'
    if (dart.library.io) 'package:bonfire/features/spaces/utils/calendar_export_io.dart'
    as impl;
import 'package:bonfire/shared/utils/download_attachment.dart'
    show sanitizeAttachmentFilename;

/// How an [exportCalendarFile] call completed.
enum CalendarExportOutcome {
  /// The `.ics` file was saved to a destination chosen by the user.
  saved,

  /// Handed to the browser's download manager (web).
  downloaded,

  /// The user dismissed the save dialog.
  cancelled,

  /// Export failed; [CalendarExportResult.error] holds a user-facing message.
  failed,
}

/// Outcome of exporting an `.ics` calendar file.
class CalendarExportResult {
  const CalendarExportResult._(this.outcome, {this.path, this.error});

  const CalendarExportResult.saved(String path)
    : this._(CalendarExportOutcome.saved, path: path);

  const CalendarExportResult.downloaded()
    : this._(CalendarExportOutcome.downloaded);

  const CalendarExportResult.cancelled()
    : this._(CalendarExportOutcome.cancelled);

  const CalendarExportResult.failed(String error)
    : this._(CalendarExportOutcome.failed, error: error);

  final CalendarExportOutcome outcome;
  final String? path;
  final String? error;

  bool get ok =>
      outcome == CalendarExportOutcome.saved ||
      outcome == CalendarExportOutcome.downloaded;
}

/// Exports [icsContent] as a sanitized `.ics` file named [fileName].
///
/// Never throws for expected platform/I/O failures — inspect
/// [CalendarExportResult.outcome].
Future<CalendarExportResult> exportCalendarFile({
  required String icsContent,
  required String fileName,
}) {
  var safeName = sanitizeAttachmentFilename(fileName, fallback: 'event.ics');
  if (!safeName.toLowerCase().endsWith('.ics')) {
    safeName = '$safeName.ics';
  }
  final bytes = Uint8List.fromList(utf8.encode(icsContent));
  return impl.exportCalendarBytes(bytes, fileName: safeName);
}
