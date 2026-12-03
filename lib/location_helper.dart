import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

/// Captures real device GPS - this is the actual fix for "location not
/// recorded": a phone's own GPS chip, not a desktop browser's location
/// prompt (which the backend "+New" button could never reliably trigger).
class LocationHelper {
  static bool _permissionOk = false;

  /// Asks for the location permission once (the phone remembers the answer,
  /// so the user is not prompted again). Returns true when granted.
  static Future<bool> ensurePermission() async {
    if (_permissionOk) return true;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    _permissionOk = p == LocationPermission.always || p == LocationPermission.whileInUse;
    return _permissionOk;
  }

  /// Gate used before a check-in. Shows a dialog ONLY when something is
  /// missing: GPS switched off -> "Enable GPS" (opens phone location
  /// settings); permission refused -> "Open Settings". Nothing is shown when
  /// GPS is on and allowed.
  static Future<bool> ensureReady(BuildContext context) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!await Geolocator.isLocationServiceEnabled()) {
        final go = await _ask(context, 'GPS is off', 'Turn on GPS (location) to check in.', 'Enable GPS');
        if (go != true) return false;
        await Geolocator.openLocationSettings();
        await Future.delayed(const Duration(seconds: 2));
        continue;
      }
      if (!await ensurePermission()) {
        final go = await _ask(context, 'Location permission needed',
            'Allow location access for this app to check in.', 'Open Settings');
        if (go != true) return false;
        await Geolocator.openAppSettings();
        await Future.delayed(const Duration(seconds: 2));
        continue;
      }
      return true;
    }
    return false;
  }

  static Future<bool?> _ask(BuildContext context, String title, String msg, String action) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
  }

  static Future<Position?> getCurrentPosition() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw LocationException('Location services are turned off on this phone. Please enable GPS/Location.');
    }

    if (!await ensurePermission()) {
      throw LocationException('Location permission is off. Allow location for this app in phone settings.');
    }

    return Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 20),
    );
  }
}

class LocationException implements Exception {
  final String message;
  LocationException(this.message);
  @override
  String toString() => message;
}
