import 'secret_store.dart';

/// Web preview store. Browsers do not have an OS keyring; the web build is a
/// UI preview only and never persists the identity.
class PlatformSecretStore extends MemorySecretStore {
  PlatformSecretStore();
}
