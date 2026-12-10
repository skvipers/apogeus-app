abstract interface class OwnerAuth {
  Future<void> signIn(Uri instance);
  Future<void> signOut();
}

abstract interface class SecureStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

typedef OwnerSession = ({
  String accountId,
  String deviceId,
  String instanceId,
  String assistantId,
  String assistantName,
  String conversationId,
});

abstract interface class ApogeusApi {
  Future<OwnerSession> session();
  Future<Map<String, Object?>> snapshot();
  Stream<Map<String, Object?>> eventsAfter(String cursor);
}
