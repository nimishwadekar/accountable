/// A browser history change reported to the app: the app route the browser
/// moved to, and whether that history entry was created by the app.
typedef NavigationChange = ({String path, bool isAppEntry});

class NavigationHistory {
  static void captureInitialPath() {}

  String get currentPath => '/';
  Stream<NavigationChange> get changes => const Stream.empty();
  void push(String path) {}
  void replace(String path) {}
  void dispose() {}
}
