import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'elang_captcha_templates.dart';

class ElangOcrResult {
  final String? code;
  final String rawCode;
  final double confidence;
  final double margin;

  const ElangOcrResult({
    required this.code,
    required this.rawCode,
    required this.confidence,
    required this.margin,
  });
}

/// 慧学外语图形验证码离线识别：固定 4 槽位纯色数字 + 归一化互相关模板匹配。
class ElangCaptchaOcr {
  static const int templateWidth = 30;
  static const int templateHeight = 44;
  static const double _templateScale = 40.0;
  static const double kMinConfidence = 0.55;
  static const double kMinMargin = 0.05;
  static const int _slotCount = 4;

  static Map<String, List<double>>? _templates;

  static Map<String, List<double>> _loadTemplates() {
    final cached = _templates;
    if (cached != null) return cached;
    final map = <String, List<double>>{};
    for (final entry in kElangDigitTemplateBase64.entries) {
      final bytes = base64Decode(entry.value);
      final values = List<double>.filled(bytes.length, 0);
      for (var i = 0; i < bytes.length; i++) {
        final v = bytes[i] >= 128 ? bytes[i] - 256 : bytes[i];
        values[i] = v / _templateScale;
      }
      map[entry.key] = values;
    }
    _templates = map;
    return map;
  }

  static ElangOcrResult recognize(Uint8List pngBytes) {
    final digits = extractNormalizedDigits(pngBytes);
    if (digits == null || digits.length != _slotCount) {
      return const ElangOcrResult(
          code: null, rawCode: '', confidence: 0, margin: 0);
    }
    final templates = _loadTemplates();
    final raw = StringBuffer();
    var minConfidence = double.infinity;
    var minMargin = double.infinity;
    for (final v in digits) {
      final scored = <MapEntry<String, double>>[];
      templates.forEach((digit, t) {
        scored.add(MapEntry(digit, _dot(v, t)));
      });
      scored.sort((a, b) => b.value.compareTo(a.value));
      final top = scored[0];
      final second = scored[1];
      raw.write(top.key);
      if (top.value < minConfidence) minConfidence = top.value;
      final margin = top.value - second.value;
      if (margin < minMargin) minMargin = margin;
    }
    final rawCode = raw.toString();
    final confident =
        minConfidence >= kMinConfidence && minMargin >= kMinMargin;
    return ElangOcrResult(
      code: confident ? rawCode : null,
      rawCode: rawCode,
      confidence: minConfidence,
      margin: minMargin,
    );
  }

  static double _dot(List<double> a, List<double> b) {
    final n = a.length < b.length ? a.length : b.length;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += a[i] * b[i];
    }
    return n == 0 ? 0 : sum / n;
  }

  /// 返回 4 个归一化数字掩码（30x44）；失败返回 null。
  static List<List<double>>? extractNormalizedDigits(Uint8List pngBytes) {
    img.Image? image;
    try {
      image = img.decodeImage(pngBytes);
    } catch (_) {
      return null;
    }
    if (image == null || image.width < 8 || image.height < 8) return null;
    final result = <List<double>>[];
    for (var slot = 0; slot < _slotCount; slot++) {
      final digit = _extractSlot(image, slot);
      if (digit == null) return null;
      result.add(digit);
    }
    return result;
  }

  static List<double>? _extractSlot(img.Image image, int slot) {
    final w = image.width;
    final h = image.height;
    final slotWidth = w / _slotCount;
    final x0 = math.max(0, math.min(w, (slot * slotWidth).floor()));
    final x1 = math.max(0, math.min(w, ((slot + 1) * slotWidth).ceil()));
    if (x1 <= x0) return null;

    final counts = <int, int>{};
    for (var y = 0; y < h; y++) {
      for (var x = x0; x < x1; x++) {
        final p = image.getPixel(x, y);
        final r = img.getRed(p);
        final g = img.getGreen(p);
        final b = img.getBlue(p);
        if (r >= 250 && g >= 250 && b >= 250) continue;
        final key = (r << 16) | (g << 8) | b;
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    int? core;
    var coreCount = 0;
    counts.forEach((key, count) {
      if (count > coreCount) {
        coreCount = count;
        core = key;
      }
    });
    if (core == null || coreCount < 150) return null;
    final coreValue = core!;
    final cr = (coreValue >> 16) & 0xff;
    final cg = (coreValue >> 8) & 0xff;
    final cb = coreValue & 0xff;

    final xa = math.max(0, x0 - 6);
    final xb = math.min(w, x1 + 6);
    final mw = xb - xa;
    if (mw <= 0) return null;
    final mask = Uint8List(h * mw);
    for (var y = 0; y < h; y++) {
      for (var x = xa; x < xb; x++) {
        final p = image.getPixel(x, y);
        final d = (img.getRed(p) - cr).abs() +
            (img.getGreen(p) - cg).abs() +
            (img.getBlue(p) - cb).abs();
        if (d < 60) mask[y * mw + (x - xa)] = 1;
      }
    }

    final visited = Uint8List(h * mw);
    List<int>? best;
    final queue = ListQueue<int>();
    for (var start = 0; start < mask.length; start++) {
      if (mask[start] == 0 || visited[start] == 1) continue;
      queue.clear();
      queue.add(start);
      visited[start] = 1;
      final points = <int>[];
      while (queue.isNotEmpty) {
        final idx = queue.removeFirst();
        points.add(idx);
        final y = idx ~/ mw;
        final x = idx % mw;
        if (y > 0) {
          final n = idx - mw;
          if (mask[n] == 1 && visited[n] == 0) {
            visited[n] = 1;
            queue.add(n);
          }
        }
        if (y < h - 1) {
          final n = idx + mw;
          if (mask[n] == 1 && visited[n] == 0) {
            visited[n] = 1;
            queue.add(n);
          }
        }
        if (x > 0) {
          final n = idx - 1;
          if (mask[n] == 1 && visited[n] == 0) {
            visited[n] = 1;
            queue.add(n);
          }
        }
        if (x < mw - 1) {
          final n = idx + 1;
          if (mask[n] == 1 && visited[n] == 0) {
            visited[n] = 1;
            queue.add(n);
          }
        }
      }
      if (best == null || points.length > best.length) best = points;
    }
    if (best == null || best.length < 80) return null;

    var minX = mw, maxX = -1, minY = h, maxY = -1;
    for (final idx in best) {
      final y = idx ~/ mw;
      final x = idx % mw;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    final cw = maxX - minX + 1;
    final ch = maxY - minY + 1;
    if (cw <= 0 || ch <= 0) return null;
    final crop = List<double>.filled(cw * ch, 0);
    for (final idx in best) {
      final y = idx ~/ mw;
      final x = idx % mw;
      crop[(y - minY) * cw + (x - minX)] = 1.0;
    }
    final resized =
        _resizeBilinear(crop, cw, ch, templateWidth, templateHeight);
    var mean = 0.0;
    for (final v in resized) {
      mean += v;
    }
    mean /= resized.length;
    var variance = 0.0;
    for (final v in resized) {
      final d = v - mean;
      variance += d * d;
    }
    final std = math.sqrt(variance / resized.length);
    final denom = std + 1e-6;
    return [for (final v in resized) (v - mean) / denom];
  }

  static List<double> _resizeBilinear(
      List<double> src, int sw, int sh, int dw, int dh) {
    final out = List<double>.filled(dw * dh, 0);
    final sxScale = sw / dw;
    final syScale = sh / dh;
    for (var y = 0; y < dh; y++) {
      final fy = (y + 0.5) * syScale - 0.5;
      final y0 = fy.floor();
      final wy = fy - y0;
      final y0c = math.max(0, math.min(sh - 1, y0));
      final y1c = math.max(0, math.min(sh - 1, y0 + 1));
      for (var x = 0; x < dw; x++) {
        final fx = (x + 0.5) * sxScale - 0.5;
        final x0 = fx.floor();
        final wx = fx - x0;
        final x0c = math.max(0, math.min(sw - 1, x0));
        final x1c = math.max(0, math.min(sw - 1, x0 + 1));
        final v00 = src[y0c * sw + x0c];
        final v01 = src[y0c * sw + x1c];
        final v10 = src[y1c * sw + x0c];
        final v11 = src[y1c * sw + x1c];
        final top = v00 * (1 - wx) + v01 * wx;
        final bottom = v10 * (1 - wx) + v11 * wx;
        out[y * dw + x] = top * (1 - wy) + bottom * wy;
      }
    }
    return out;
  }
}
