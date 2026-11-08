import 'profile.dart';

typedef StoredProfiles = ({List<Profile> profiles, String? selectedId});

abstract interface class ProfileStore {
  Future<String> installationId();
  Future<StoredProfiles?> load();
  Future<void> save(StoredProfiles snapshot);
}
