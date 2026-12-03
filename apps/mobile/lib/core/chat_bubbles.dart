import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef BubbleStatus = ({
  bool supported,
  bool enabled,
  bool notifications,
  bool allowed,
});

const bubbleChannel = MethodChannel('talkie/bubbles');
final _idPattern = RegExp(r'^[1-9][0-9]{0,19}$');
final _floatingModeChanges = ValueNotifier(0);
Listenable get floatingModeChanges => _floatingModeChanges;

bool validBubbleId(String? id) => id != null && _idPattern.hasMatch(id);
bool get bubblePlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<BubbleStatus> bubbleStatus(String? device) async {
  final values = bubblePlatform
      ? await bubbleChannel
            .invokeMapMethod<String, bool>('status', {'device': device})
            .catchError((Object _) => null)
      : null;
  return (
    supported: values?['supported'] == true,
    enabled: values?['enabled'] == true,
    notifications: values?['notifications'] == true,
    allowed: values?['allowed'] == true,
  );
}

Future<void> setChatBubbles(String? device, bool enable) async {
  if (bubblePlatform && validBubbleId(device)) {
    await bubbleChannel.invokeMethod<void>(enable ? 'enable' : 'disable', {
      'device': device,
    });
    _floatingModeChanges.value++;
  }
}

/// Messenger-style chat heads: round photos over other apps (Android, needs "display over other apps").
typedef ChatHeadStatus = ({bool supported, bool permission, bool enabled});

Future<ChatHeadStatus> chatHeadStatus(String? device) async {
  final values = bubblePlatform
      ? await bubbleChannel.invokeMapMethod<String, bool>('headsStatus', {'device': device}).catchError((Object _) => null)
      : null;
  return (supported: values?['supported'] == true, permission: values?['permission'] == true, enabled: values?['enabled'] == true);
}

Future<void> setChatHeads(String? device, bool enable) async {
  if (!bubblePlatform || !validBubbleId(device)) return;
  await bubbleChannel.invokeMethod<void>(enable ? 'headsEnable' : 'headsDisable', {'device': device});
  _floatingModeChanges.value++;
}

Future<void> openChatHeadPermission() async {
  if (bubblePlatform) await bubbleChannel.invokeMethod<void>('headsPermission').catchError((Object _) {});
}

/// Shows (or bumps) the head for this chat. False when chat heads are off or not allowed.
Future<bool> showChatHead({required String? device, required String conversation, required String title, String? text, Uint8List? avatar, bool unread = true}) async {
  if (!bubblePlatform || !validBubbleId(device) || !validBubbleId(conversation)) return false;
  final shown = await bubbleChannel.invokeMethod<bool>('showHead', {
    'device': device,
    'conversation': conversation,
    'title': title,
    'unread': unread,
    'text': ?text,
    'avatar': ?avatar,
  }).catchError((Object _) => false);
  return shown == true;
}

void hideChatHead(String conversation) {
  if (bubblePlatform && validBubbleId(conversation)) {
    bubbleChannel.invokeMethod<void>('hideHead', {'conversation': conversation}).catchError((Object _) {});
  }
}
