import '../core/api.dart';
import '../core/crypto.dart';
import '../core/session.dart';
import 'chat.dart';
import 'models.dart';

String? historyTransferCode(Session session) {
  final id = session.deviceId;
  final key = session.keys?.publicKey;
  return id == null || key == null ? null : '$id.$key';
}

String historyApprovalCode(String identityKey) => Crypto.instance.safetyNumber(identityKey, identityKey).replaceAll(' ', '').substring(0, 12);

Future<({int added, int unreadable})> recoverHistory(Chat chat, String code, bool setup) async {
  final pair = Crypto.instance.recoveryPair(code);
  final result = setup ? await api.put('/chat/history/backup', {'identityKey': pair.publicKey}) : await api.get('/chat/history/backup');
  final backup = result['backup'];
  if (backup == null || backup['identityKey'] != pair.publicKey) throw const FormatException('Recovery key does not match');
  final target = historyTransferCode(chat.session);
  if (target == null) throw StateError('Device is still connecting');
  final saved = await transferHistory(chat, "${backup['deviceId']}.${backup['identityKey']}", purpose: 'backup');
  final restored = await transferHistory(chat, target, purpose: 'restore', readWith: pair);
  await chat.refreshRestoredHistory();
  return (added: restored.added, unreadable: saved.unreadable + restored.unreadable);
}

Future<({int added, int unreadable})> transferHistory(Chat chat, String code, {String? purpose, DeviceKeyPair? readWith}) async {
  final session = chat.session;
  final sourceId = session.deviceId;
  final source = session.keys;
  final match = RegExp(r'^([1-9]\d{0,19})\.([A-Za-z0-9_-]{43})$').firstMatch(code.trim());
  if (match == null || source == null || sourceId == null || purpose == null && match[1] == sourceId) throw const FormatException('Invalid device code');
  final recipient = Recipient(deviceId: match[1]!, identityKey: match[2]!);
  final target = {'deviceId': recipient.deviceId, 'identityKey': recipient.identityKey};
  final crypto = Crypto.instance;
  String? before;
  var added = 0;
  var unreadable = 0;
  do {
    if (session.deviceId != sourceId) throw StateError('Source device changed');
    final query = Uri(queryParameters: {...target, 'purpose': ?purpose, 'before': ?before}).query;
    final page = await api.get('/chat/history/transfer?$query') as Json;
    final entries = (page['keys'] as List).cast<Json>();
    final senders = await chat.keysFor(entries.map((item) => item['keySenderDeviceId'] as String));
    final keys = <Json>[];
    for (final item in entries) {
      final sender = senders[item['keySenderDeviceId']];
      try {
        if (sender == null) throw StateError('Missing sender key');
        final secret = crypto.openSecret(item['sealedKey'] as String, sender, readWith ?? source);
        keys.add({
          'messageId': item['messageId'],
          'nonce': item['nonce'],
          'sealedKey': crypto.sealSecret(secret, source, [recipient]).single.sealedKey,
        });
      } catch (_) {
        unreadable++;
      }
    }
    if (keys.isNotEmpty) {
      final result = await api.post('/chat/history/transfer', {'target': target, 'purpose': ?purpose, 'keys': keys}) as Json;
      added += result['added'] as int;
    }
    before = page['nextBefore'] as String?;
  } while (before != null);
  if (purpose == null) await api.post('/chat/history/requests/complete', {...target, 'transferred': added > 0});
  return (added: added, unreadable: unreadable);
}

// ───────── Backup PIN ─────────

class PinStatus {
  const PinStatus({required this.isSet, required this.canManage, this.salt, this.attemptsLeft = 0});
  final bool isSet;
  final bool canManage;
  final String? salt;
  final int attemptsLeft;
}

Future<PinStatus> pinStatus() async {
  final result = await retryTemporary(() => api.get('/chat/history/pin')) as Json;
  final pin = result['pin'] as Json?;
  return PinStatus(
    isSet: pin != null,
    canManage: result['canManage'] == true,
    salt: pin?['salt'] as String?,
    attemptsLeft: (pin?['attemptsLeft'] as num?)?.toInt() ?? 0,
  );
}

/// The recovery key behind the PIN. Throws [ApiError] with code bad_request (details.attemptsLeft) on a wrong PIN.
Future<String> unlockPin(String pin) async {
  final status = await pinStatus();
  if (!status.isSet || status.salt == null) throw ApiError(404, 'not_found', 'No backup PIN is set for this account.');
  final crypto = Crypto.instance;
  final keys = crypto.pinKeys(pin, status.salt!);
  final result = await api.post('/chat/history/pin/unlock', {'authKey': keys.authKey}) as Json;
  return crypto.unwrapRecovery(result['wrapped'] as String, keys.wrapSeed, result['serverKey'] as String);
}

/// Sets (or changes) the backup PIN, then backs up every chat this device can read.
/// An account that already has a backup needs its key: from the old PIN or a saved recovery key.
Future<({int added, int unreadable})> setupPin(Chat chat, String pin, {String? currentCode}) async {
  final crypto = Crypto.instance;
  final existing = (await retryTemporary(() => api.get('/chat/history/backup')))['backup'];
  final code = currentCode ?? (existing == null ? crypto.newRecoveryCode() : null);
  if (code == null) throw const FormatException('current key needed');
  final pair = crypto.recoveryPair(code);
  if (existing != null && existing['identityKey'] != pair.publicKey) throw const FormatException('Recovery key does not match');
  final salt = crypto.newPinSalt();
  final prepared = await api.post('/chat/history/pin/prepare', {'salt': salt}) as Json;
  final keys = crypto.pinKeys(pin, salt);
  await api.put('/chat/history/pin', {
    'salt': salt,
    'authKey': keys.authKey,
    'wrapped': crypto.wrapRecovery(code, keys.wrapSeed, prepared['serverKey'] as String),
    'identityKey': pair.publicKey,
  });
  return recoverHistory(chat, code, false);
}

/// Restores chats on this device with the backup PIN.
Future<({int added, int unreadable})> restoreWithPin(Chat chat, String pin) async => recoverHistory(chat, await unlockPin(pin), false);
