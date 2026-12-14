import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';

/// Live camera capture for check-in. Camera only (no gallery), compressed so
/// the upload stays small on mobile data.
class PhotoHelper {
  static final _picker = ImagePicker();

  /// Returns base64 JPEG, or null if the user cancelled.
  static Future<String?> takeCheckinPhoto() async {
    final x = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 60,
      maxWidth: 1280,
      maxHeight: 1280,
    );
    if (x == null) return null;
    return base64Encode(await File(x.path).readAsBytes());
  }
}

/// Seconds still to wait before check-out is allowed (0 = allowed).
int checkoutWaitSeconds(String? checkinUtc, int minMinutes) {
  if (checkinUtc == null || minMinutes <= 0) return 0;
  final t = DateTime.tryParse('${checkinUtc.replaceFirst(' ', 'T')}Z');
  if (t == null) return 0;
  final left = minMinutes * 60 - DateTime.now().toUtc().difference(t).inSeconds;
  return left > 0 ? left : 0;
}

String fmtWait(int secs) {
  final m = (secs ~/ 60).toString().padLeft(2, '0');
  final s = (secs % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Server UTC time string -> local "dd-MM HH:mm" (or '-' if empty).
String fmtLocalTime(String? utc) {
  if (utc == null || utc.isEmpty) return '-';
  final t = DateTime.tryParse('${utc.replaceFirst(' ', 'T')}Z');
  if (t == null) return utc;
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}-${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
}
