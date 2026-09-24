/// Native builds have no service-worker cache; nothing to bust.
Future<bool> hardRefresh() async => false;
