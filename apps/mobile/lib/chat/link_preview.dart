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

class SocialVideo {
  const SocialVideo(this.kind, this.id);
  final String kind, id;
  String get provider => switch (kind) {
    'tiktok' => 'TikTok', 'youtube' || 'youtube-shorts' => 'YouTube',
    'instagram-reel' => 'Instagram', 'vimeo' => 'Vimeo', _ => 'Facebook',
  };
  String get title => switch (kind) {
    'facebook-reel' => 'Facebook Reel', 'instagram-reel' => 'Instagram Reel',
    'youtube-shorts' => 'YouTube Short', _ => '$provider video',
  };

  static final _numericId = RegExp(r'^\d{5,25}$');

  // Android loads the embed as the main document so WebView can report
  // navigation failures instead of leaving an error inside a nested frame.
  Uri? get facebookPlayer {
    if ((kind != 'facebook-reel' && kind != 'facebook-video') || !_numericId.hasMatch(id)) return null;
    final target = kind == 'facebook-reel'
        ? Uri.https('www.facebook.com', '/reel/$id/')
        : Uri.https('www.facebook.com', '/watch/', {'v': id});
    return Uri.https('www.facebook.com', '/plugins/video.php', {
      'href': target.toString(), 'show_text': 'false', 'autoplay': 'false',
    });
  }

  static SocialVideo? forLink(Uri url, Object? data) {
    if (url.scheme != 'https' || url.userInfo.isNotEmpty || (url.hasPort && url.port != 443)) return null;
    final tiktok = const {'tiktok.com', 'www.tiktok.com', 'm.tiktok.com', 'vm.tiktok.com', 'vt.tiktok.com'}.contains(url.host);
    final facebook = const {'facebook.com', 'www.facebook.com', 'm.facebook.com', 'web.facebook.com', 'fb.watch'}.contains(url.host);
    final instagram = const {'instagram.com', 'www.instagram.com', 'm.instagram.com'}.contains(url.host);
    if (const {'youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be'}.contains(url.host)) {
      final shorts = RegExp(r'^/shorts/([\w-]+)/?$').firstMatch(url.path)?.group(1);
      final id = url.host == 'youtu.be' ? RegExp(r'^/([\w-]+)/?$').firstMatch(url.path)?.group(1)
        : RegExp(r'^/watch/?$').hasMatch(url.path) ? url.queryParameters['v']
        : shorts ?? RegExp(r'^/(?:live|embed)/([\w-]+)/?$').firstMatch(url.path)?.group(1);
      return id != null && RegExp(r'^[\w-]{11}$').hasMatch(id)
        ? SocialVideo(shorts != null && url.host != 'youtu.be' ? 'youtube-shorts' : 'youtube', id) : null;
    }
    if (instagram) {
      final id = RegExp(r'^/(?:reels?|tv)/([\w-]{5,24})/?$').firstMatch(url.path)?.group(1);
      if (id != null) return SocialVideo('instagram-reel', id);
      if (RegExp(r'^/share/(?:reel/)?[\w-]+/?$').hasMatch(url.path) && data is Map &&
          data['kind'] == 'instagram-reel' && data['id'] is String && RegExp(r'^[\w-]{5,24}$').hasMatch(data['id'] as String)) {
        return SocialVideo('instagram-reel', data['id'] as String);
      }
      return null;
    }
    if (const {'vimeo.com', 'www.vimeo.com', 'player.vimeo.com'}.contains(url.host)) {
      final id = (url.host == 'player.vimeo.com' ? RegExp(r'^/video/(\d{5,15})/?$') : RegExp(r'^/(\d{5,15})/?$'))
        .firstMatch(url.path)?.group(1);
      return id == null ? null : SocialVideo('vimeo', id);
    }
    if (!tiktok && !facebook) return null;
    if (tiktok) {
      final id = RegExp(r'^/@[^/]+/video/(\d+)/?$').firstMatch(url.path)?.group(1);
      if (id != null && _numericId.hasMatch(id)) return SocialVideo('tiktok', id);
    } else {
      final reel = RegExp(r'^/reels?/(\d+)/?$').firstMatch(url.path)?.group(1);
      if (reel != null && _numericId.hasMatch(reel)) return SocialVideo('facebook-reel', reel);
      final id = RegExp(r'^/(watch/?|video\.php)$').hasMatch(url.path) ? url.queryParameters['v']
          : RegExp(r'^/(?:[^/]+/)?videos/(?:[^/]+/)?(\d+)/?$').firstMatch(url.path)?.group(1);
      if (id != null && _numericId.hasMatch(id)) return SocialVideo('facebook-video', id);
    }
    if (data is! Map || data['id'] is! String || !_numericId.hasMatch(data['id'] as String)) return null;
    final kind = data['kind'], id = data['id'] as String;
    if (tiktok && kind == 'tiktok' && (const {'vm.tiktok.com', 'vt.tiktok.com'}.contains(url.host) || url.path.startsWith('/t/'))) return SocialVideo('tiktok', id);
    if (facebook && (url.host == 'fb.watch' || RegExp(r'^/share/[prv]/').hasMatch(url.path)) && (kind == 'facebook-reel' || kind == 'facebook-video')) {
      return SocialVideo(kind as String, id);
    }
    return null;
  }
}

class LinkPreview {
  const LinkPreview(this.url, this.title, this.description, this.video, this.inlineImage, {this.socialVideo});
  final Uri url;
  final String title, description;
  final bool video;
  final String? inlineImage;
  final SocialVideo? socialVideo;

  static LinkPreview? fromBody(Object? value, String text) {
    if (value is! Map) return null;
    final raw = value['url'], title = value['title'], description = value['description'], thumbnail = value['thumbnail'];
    if (raw is! String || raw != previewUrl(text) || title is! String || title.trim().isEmpty) return null;
    final url = Uri.parse(raw);
    final social = SocialVideo.forLink(url, value['socialVideo']);
    return LinkPreview(url, _limit(title, 240), description is String ? _limit(description, 500) : '',
      social != null || value['video'] == true, thumbnail is String && thumbnail.length <= 66000 ? _raster.firstMatch(thumbnail)?.group(1) : null,
      socialVideo: social);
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
    if (preview is Map<String, dynamic> && LinkPreview.fromBody(preview, text) != null) return preview;
  } catch (_) { /* Sharing a link is available even if a preview can't be fetched. */ }
  final video = SocialVideo.forLink(Uri.parse(url), null);
  return video == null ? null : {'url': url, 'title': video.title, 'video': true, 'socialVideo': {'kind': video.kind, 'id': video.id}};
}
