final class SafeLinkPolicy {
  const SafeLinkPolicy();
  bool isAllowed(Uri uri) =>
      uri.scheme.toLowerCase() == 'https' && uri.host.isNotEmpty;

  Future<bool> confirm(
    Uri uri,
    Future<bool> Function(Uri uri)? confirmation,
  ) async {
    if (!isAllowed(uri)) return false;
    return confirmation == null ? false : confirmation(uri);
  }
}
