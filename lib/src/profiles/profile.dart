typedef SubscriptionSource = ({String id, String host});

final class Profile {
  const Profile(
    this.id,
    this.name,
    this.protocol,
    this.endpoint, {
    this.protocolId,
    this.configuration,
    this.subscription,
    this.subscriptionUrl,
    this.settings = const {},
    this.credentials = const {},
  });

  final String id;
  final String name;
  final String protocol;
  final String endpoint;
  final String? protocolId;
  final String? configuration;
  final SubscriptionSource? subscription;
  // Bearer URL stored only in the encrypted profile store, never in logs.
  final String? subscriptionUrl;
  final Map<String, String> settings;
  final Map<String, String> credentials;
}
