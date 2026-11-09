import '../localization/relink_strings.dart';

import '../profiles/profile.dart';

List<Profile> get previewProfiles => [
  Profile(
    'primary',
    tr(TextId.primaryProfile),
    'AmneziaWG 3.1',
    'vpn.example.test:51820',
  ),
  Profile(
    'backup',
    tr(TextId.backupProfile),
    'VLESS',
    'vpn.example.test:35001',
  ),
];
