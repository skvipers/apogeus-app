import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _NoPreferencesDirectory extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => null;
}

void useInMemoryPreferences() {
  final previous = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _NoPreferencesDirectory();
  addTearDown(() => PathProviderPlatform.instance = previous);
}
