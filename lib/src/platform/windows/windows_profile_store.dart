import 'dart:io';

import '../../profiles/protected_profile_store.dart';

final class WindowsProfileStore extends ProtectedProfileStore {
  WindowsProfileStore(String localAppData)
    : super(Directory('$localAppData\\SkyRelink'));
}
