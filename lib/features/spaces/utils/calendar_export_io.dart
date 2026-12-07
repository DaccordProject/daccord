/// Native (`dart:io`) implementation of [exportCalendarFile].
///
/// Reached through `calendar_export.dart`'s conditional import — do not import
/// directly from UI code.
library;

import 'dart:io';

import 'package:bonfire/features/spaces/utils/calendar_export.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:universal_platform/universal_platform.dart';

typedef _SavePicker =
    Future<String?> Function({
      required String dialogTitle,
      required String fileName,
      required Uint8List bytes,
      required bool isDesktop,
    });

Future<String?> _defaultSavePicker({
  required String dialogTitle,
  required String fileName,
  required Uint8List bytes,
  required bool isDesktop,
}) {
  if (isDesktop) {
    return FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: const ['ics'],
    );
  }
  // On iOS and Android, pass raw bytes without custom extension filtering so
  // the OS save/export sheet accepts `.ics` cleanly across UTIs/SAF providers.
  return FilePicker.platform.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
  );
}

Future<CalendarExportResult> exportCalendarBytes(
  Uint8List bytes, {
  required String fileName,
}) => _exportCalendarBytes(
  bytes,
  fileName: fileName,
  isDesktop: UniversalPlatform.isDesktop,
  savePicker: _defaultSavePicker,
);

/// Test seam for exercising both desktop and mobile native paths without
/// invoking platform file-picker plugins.
@visibleForTesting
Future<CalendarExportResult> exportCalendarBytesForTesting(
  Uint8List bytes, {
  required String fileName,
  required bool isDesktop,
  required Future<String?> Function({
    required String dialogTitle,
    required String fileName,
    required Uint8List bytes,
    required bool isDesktop,
  })
  savePicker,
}) => _exportCalendarBytes(
  bytes,
  fileName: fileName,
  isDesktop: isDesktop,
  savePicker: savePicker,
);

Future<CalendarExportResult> _exportCalendarBytes(
  Uint8List bytes, {
  required String fileName,
  required bool isDesktop,
  required _SavePicker savePicker,
}) async {
  try {
    final chosen = await savePicker(
      dialogTitle: 'Add to calendar',
      fileName: fileName,
      bytes: bytes,
      isDesktop: isDesktop,
    );
    if (chosen == null || chosen.isEmpty) {
      return const CalendarExportResult.cancelled();
    }
    if (isDesktop) {
      await File(chosen).writeAsBytes(bytes, flush: true);
    }
    return CalendarExportResult.saved(chosen);
  } catch (error) {
    debugPrint('Calendar export failed: $error');
    return const CalendarExportResult.failed(
      'Could not save the calendar file.',
    );
  }
}
