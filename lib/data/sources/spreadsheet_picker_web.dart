import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Opens Google's spreadsheet picker over the app and resolves with the
/// picked spreadsheet's ID and name, or null when the dialog is canceled.
///
/// The picker and its script are provided by web/index.html
/// (`window.__accountableOpenSpreadsheetPicker`), which loads the Google API
/// loader and the picker module on demand. Selecting a file in Google's own
/// dialog is what records the per-file `drive.file` access grant, so the
/// [appId] (the Cloud project number) must match the OAuth client that
/// issued [accessToken].
Future<({String id, String name})?> openSpreadsheetPicker({
  required String accessToken,
  required String appId,
  String? developerKey,
  String? title,
}) async {
  final options = JSObject();
  options.setProperty('token'.toJS, accessToken.toJS);
  options.setProperty('appId'.toJS, appId.toJS);
  if (developerKey != null && developerKey.isNotEmpty) {
    options.setProperty('developerKey'.toJS, developerKey.toJS);
  }
  if (title != null && title.isNotEmpty) {
    options.setProperty('title'.toJS, title.toJS);
  }
  final result = await _openSpreadsheetPicker(options).toDart.timeout(
    // A picker dialog that failed to render never calls back; treat that
    // as a cancellation after a generous window instead of hanging forever.
    const Duration(minutes: 5),
    onTimeout: () => null,
  );
  if (result == null || result.isUndefinedOrNull) return null;
  final selection = result as JSObject;
  final id = selection.getProperty<JSString?>('id'.toJS)?.toDart;
  final name = selection.getProperty<JSString?>('name'.toJS)?.toDart;
  if (id == null || id.isEmpty) return null;
  return (id: id, name: name ?? '');
}

@JS('__accountableOpenSpreadsheetPicker')
external JSPromise<JSAny?> _openSpreadsheetPicker(JSObject options);
