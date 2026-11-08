import 'profile.dart';

List<Profile> mergeProfiles(List<Profile> existing, List<Profile> incoming) {
  final ids = incoming.map((profile) => profile.id).toSet();
  final sources = incoming
      .map((profile) => profile.subscription?.id)
      .nonNulls
      .toSet();
  return [
    for (final profile in existing)
      if (!ids.contains(profile.id) &&
          !sources.contains(profile.subscription?.id) &&
          !(profile.id == 'local-awg' &&
              incoming.any(
                (item) =>
                    item.subscription == null &&
                    item.configuration == profile.configuration,
              )))
        profile,
    ...incoming,
  ];
}
