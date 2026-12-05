import 'package:web/web.dart' as web;

/// Sets the browser tab title, which browsers also show for the page's
/// history entries.
void setDocumentTitle(String title) => web.document.title = title;
