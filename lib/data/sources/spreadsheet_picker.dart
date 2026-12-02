export 'spreadsheet_picker_stub.dart'
    if (dart.library.html) 'spreadsheet_picker_web.dart';

/// The spreadsheet the user picked in Google's file dialog: its ID (which
/// must match the configured spreadsheet) and its display name.
typedef SpreadsheetSelection = ({String id, String name});
