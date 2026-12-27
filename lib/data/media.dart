import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

/// Helpers for chat media files kept on this phone.
class MediaFiles {
  static Future<Directory> dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/media');
    await d.create(recursive: true);
    return d;
  }

  /// Halves of big files that are still on their way.
  static Future<Directory> partial() async => Directory('${(await getApplicationSupportDirectory()).path}/partial').create(recursive: true);

  static String ext(String name) {
    // The name comes from whoever sent the file: only a plain ending may become part of a path here.
    return RegExp(r'\.([A-Za-z0-9]{1,10})$').firstMatch(name)?.group(1)!.toLowerCase() ?? '';
  }

  static String mime(String name) => switch (ext(name)) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        'pdf' => 'application/pdf',
        'doc' => 'application/msword',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'xls' => 'application/vnd.ms-excel',
        'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'ppt' => 'application/vnd.ms-powerpoint',
        'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'txt' => 'text/plain',
        'zip' => 'application/zip',
        'm4a' || 'aac' => 'audio/mp4',
        'mp3' => 'audio/mpeg',
        'mp4' => 'video/mp4',
        _ => 'application/octet-stream',
      };

  static String size(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// "38% · 34 of 88 MB": short, so it stays on one line and doesn't jump about.
  static String part(int size, double p) => '${(p * 100).floor()}% · ${partOf(size, p)}';

  static String partOf(int size, double p) {
    const mb = 1024 * 1024, gb = 1024 * mb;
    final (unit, name) = size >= gb ? (gb, 'GB') : (mb, 'MB');
    String n(double v) => v.toStringAsFixed(size >= gb || size < 10 * mb ? 1 : 0);
    return '${n(size * p / unit)} of ${n(size / unit)} $name';
  }

  /// Tiny blurred preview (base64 PNG) + original width/height.
  /// The photo as WebP: about a quarter smaller at the same look, so it sends faster.
  /// Null when it wouldn't help (animated, already WebP, or a large HD photo that should stay as it is).
  static Future<Uint8List?> webp(String path, {int quality = 80}) async {
    try {
      if (const {'gif', 'webp', 'heic'}.contains(ext(path))) return null;
      final before = await File(path).length();
      if (before > 2 * 1024 * 1024) return null;
      // The size limits only stop it from shrinking the photo.
      final out = await FlutterImageCompress.compressWithFile(path, format: CompressFormat.webp, quality: quality, minWidth: 4096, minHeight: 4096);
      return out != null && out.isNotEmpty && out.length < before * 0.95 ? out : null;
    } catch (_) {
      return null; // then it goes as it is
    }
  }

  /// A photo's bytes for sending, as small as they get.
  static Future<Uint8List> photoBytes(String path) async => await webp(path) ?? await File(path).readAsBytes();

  /// A clear small copy (base64) that still fits inside a message: [side] pixels on the short side, less if it gets too big.
  static Future<String?> preview(String path, int side) async {
    try {
      for (final (s, q) in [(side, 65), (side * 3 ~/ 4, 58), (side ~/ 2, 50), (side ~/ 3, 45)]) {
        final out = await FlutterImageCompress.compressWithFile(path, format: CompressFormat.webp, quality: q, minWidth: s, minHeight: s);
        if (out != null && out.isNotEmpty && out.length < 20000) return base64Encode(out);
      }
    } catch (_) {}
    return (await thumb(path))?.$1;
  }

  static Future<(String, int, int)?> thumb(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final full = await (await ui.instantiateImageCodec(bytes)).getNextFrame();
      final w = full.image.width, h = full.image.height;
      full.image.dispose();
      final small = await (await ui.instantiateImageCodec(bytes, targetWidth: 36)).getNextFrame();
      final png = await small.image.toByteData(format: ui.ImageByteFormat.png);
      small.image.dispose();
      if (png == null) return null;
      return (base64Encode(png.buffer.asUint8List()), w, h);
    } catch (_) {
      return null;
    }
  }

  /// Tiny preview from image bytes (e.g. a video frame).
  static Future<String?> thumbFromBytes(List<int> bytes) async {
    try {
      final small = await (await ui.instantiateImageCodec(Uint8List.fromList(bytes), targetWidth: 48)).getNextFrame();
      final png = await small.image.toByteData(format: ui.ImageByteFormat.png);
      small.image.dispose();
      return png == null ? null : base64Encode(png.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  static String fmtDur(int seconds) => '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
