package com.kodofact.talkie.bubbles;

import android.content.Context;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Build;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Call audio outputs straight from Android (12+): earpiece, loudspeaker, wired or USB-C earphones and
 * Bluetooth headsets or earbuds, and moving the call to the one picked. Older Android uses WebRTC's own routing.
 */
final class AudioRoutes implements MethodChannel.MethodCallHandler {
    private final AudioManager audio;
    private final MethodChannel channel;

    AudioRoutes(Context context, BinaryMessenger messenger) {
        audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        channel = new MethodChannel(messenger, "talkie/audio");
        channel.setMethodCallHandler(this);
    }

    void dispose() {
        channel.setMethodCallHandler(null);
    }

    static String kind(int type) {
        switch (type) {
            case AudioDeviceInfo.TYPE_BUILTIN_EARPIECE:
                return "earpiece";
            case AudioDeviceInfo.TYPE_BUILTIN_SPEAKER:
            case AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE:
                return "speaker";
            case AudioDeviceInfo.TYPE_WIRED_HEADSET:
            case AudioDeviceInfo.TYPE_WIRED_HEADPHONES:
            case AudioDeviceInfo.TYPE_USB_HEADSET:
            case AudioDeviceInfo.TYPE_USB_DEVICE:
            case AudioDeviceInfo.TYPE_LINE_ANALOG:
                return "wired";
            case AudioDeviceInfo.TYPE_BLUETOOTH_SCO:
            case AudioDeviceInfo.TYPE_BLUETOOTH_A2DP:
            case AudioDeviceInfo.TYPE_HEARING_AID:
            case 26: // TYPE_BLE_HEADSET
            case 27: // TYPE_BLE_SPEAKER
            case 30: // TYPE_BLE_BROADCAST
                return "bluetooth";
            default:
                return null;
        }
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if (Build.VERSION.SDK_INT < 31 || audio == null) {
            result.success(null);
            return;
        }
        try {
            switch (call.method) {
                case "routes" -> {
                    List<Map<String, Object>> list = new ArrayList<>();
                    Set<String> seen = new HashSet<>();
                    AudioDeviceInfo current = audio.getCommunicationDevice();
                    for (AudioDeviceInfo device : audio.getAvailableCommunicationDevices()) {
                        String kind = kind(device.getType());
                        if (kind == null) continue;
                        CharSequence product = device.getProductName();
                        String name = product == null ? "" : product.toString().trim();
                        // One row per real device: Bluetooth can show up as both call (SCO) and LE audio.
                        String key = kind + "|" + (kind.equals("speaker") || kind.equals("earpiece") ? "" : name);
                        if (!seen.add(key)) continue;
                        Map<String, Object> row = new HashMap<>();
                        row.put("id", String.valueOf(device.getId()));
                        row.put("kind", kind);
                        row.put("name", name);
                        row.put("active", current != null && (current.getId() == device.getId()
                                || (kind.equals(kind(current.getType())) && name.equals(String.valueOf(current.getProductName()).trim()))));
                        list.add(row);
                    }
                    result.success(list);
                }
                case "select" -> {
                    String id = call.argument("id");
                    boolean done = false;
                    for (AudioDeviceInfo device : audio.getAvailableCommunicationDevices()) {
                        if (String.valueOf(device.getId()).equals(id)) {
                            if (audio.getMode() != AudioManager.MODE_IN_COMMUNICATION) audio.setMode(AudioManager.MODE_IN_COMMUNICATION);
                            done = audio.setCommunicationDevice(device);
                            break;
                        }
                    }
                    result.success(done);
                }
                default -> result.notImplemented();
            }
        } catch (RuntimeException failed) {
            result.error("audio", failed.getMessage(), null);
        }
    }
}
