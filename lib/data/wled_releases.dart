import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Asks GitHub for WLED's latest release. Sends nothing about the star or this phone.
///
/// An optional extra that reaches outside the home network, so it is off unless the
/// app is built with `--dart-define=WLED_UPDATE_CHECK=true`.
class WledReleases {
  static const isEnabled = bool.fromEnvironment('WLED_UPDATE_CHECK');

  /// The newest released version, like "16.0.1", or null when it cannot be read.
  static Future<String?> readLatestVersion() async {
    if (!isEnabled) return null;
    try {
      final response = await http
          .get(Uri.parse('https://api.github.com/repos/wled/WLED/releases/latest'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final tag = '${(jsonDecode(response.body) as Map)['tag_name'] ?? ''}';
      return tag.isEmpty ? null : tag.replaceFirst(RegExp('^v'), '');
    } catch (error) {
      debugPrint('readLatestVersion: $error');
      return null;
    }
  }

  /// True when [latest] is a later version than [current]: "16.1.0" after "16.0.1".
  static bool isNewer(String latest, String current) {
    List<int> readParts(String version) => [
      for (final part in version.split(RegExp('[^0-9]+')))
        if (part.isNotEmpty) int.parse(part),
    ];
    final latestParts = readParts(latest.split('-').first);
    final currentParts = readParts(current.split('-').first);
    for (var index = 0; index < latestParts.length; index++) {
      final currentPart = index < currentParts.length ? currentParts[index] : 0;
      if (latestParts[index] != currentPart) return latestParts[index] > currentPart;
    }
    return false;
  }
}
