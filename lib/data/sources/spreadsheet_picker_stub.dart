/// Opens Google's spreadsheet picker and resolves with the picked
/// spreadsheet's ID and name, or null when the dialog is canceled.
///
/// Non-web platforms do not use the per-file picker flow: they authorize
/// through google_sign_in's OS-level flow, so there is nothing to pick.
Future<({String id, String name})?> openSpreadsheetPicker({
  required String accessToken,
  required String appId,
  String? developerKey,
  String? title,
}) async => null;
