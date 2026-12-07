/// Non-web stub for browser channel URL sync: native targets never touch
/// browser history or `package:web`.
library;

Uri? readCurrentBrowserUri() => null;

void updateBrowserChannelRoute(Uri uri, {required bool replace}) {}
