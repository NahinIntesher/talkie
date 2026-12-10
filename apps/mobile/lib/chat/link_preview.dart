import 'dart:convert';
import 'dart:typed_data';

import '../core/api.dart';

final _links = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);
final _punctuation = RegExp(r'[.,!?;:]+$');
final _raster = RegExp(r'^data:image/(?:jpeg|png|webp);base64,([A-Za-z0-9+/]+={0,2})$');

String? previewUrl(String text) {
  for (final match in _links.allMatches(text)) {
    var candidate = match[0]!.replaceFirst(_punctuation, '');
    for (final (open, close) in const [('(', ')'), ('[', ']')]) {
      int count(String char) => candidate.split(char).length - 1;
      while (candidate.endsWith(close) && count(close) > count(open)) {
        candidate = candidate.substring(0, candidate.length - 1);
      }
    }
    final uri = Uri.tryParse(candidate);
    if (candidate.length <= 2048 && uri != null && uri.host.contains('.') && uri.userInfo.isEmpty) return candidate;
  }
  return null;
}

class LinkPreview {
  const LinkPreview(this.url, this.title, this.description, this.video, this.inlineImage);
  final Uri url;
  final String title, description;
  final bool video;
  final String? inlineImage;

  static LinkPreview? fromBody(Object? value, String text) {
    if (value is! Map) return null;
    final raw = value['url'], title = value['title'], description = value['description'], thumbnail = value['thumbnail'];
    if (raw is! String || raw != previewUrl(text) || title is! String || title.trim().isEmpty) return null;
    return LinkPreview(Uri.parse(raw), _limit(title, 240), description is String ? _limit(description, 500) : '',
      value['video'] == true, thumbnail is String && thumbnail.length <= 66000 ? _raster.firstMatch(thumbnail)?.group(1) : null);
  }

  static String _limit(String value, int length) => value.length <= length ? value : value.substring(0, length);

  Uint8List? get imageBytes {
    final image = inlineImage;
    if (image == null) return null;
    try {
      return base64Decode(image);
    } on FormatException {
      return null;
    }
  }
}

Future<Map<String, dynamic>?> fetchLinkPreview(String text, String url) async {
  if (utf8.encode(text).length > 24000) return null;
  try {
    final json = await api.post('/chat/link-preview', {'url': url}).timeout(const Duration(milliseconds: 5400));
    final preview = json is Map ? json['preview'] : null;
    return preview is Map<String, dynamic> && LinkPreview.fromBody(preview, text) != null ? preview : null;
  } catch (_) {
    return null;
  }
}
