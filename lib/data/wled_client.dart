import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// A WLED device that answered on the network.
typedef FoundStar = ({String host, String name, int ledCount});

/// Everything the app says to the star's WLED firmware goes through here:
/// the JSON API over HTTP, the live websocket, file uploads and realtime UDP.
class WledClient {
  WledClient(this.host);

  final String host;
  final _httpClient = http.Client();
  RawDatagramSocket? _realtimeSocket;
  InternetAddress? _realtimeAddress;

  /// A one-off state change for a star other than the connected one. Failures are swallowed.
  static Future<void> postStateTo(String host, Map<String, dynamic> statePatch) async {
    try {
      await http
          .post(
            Uri.parse('http://$host/json/state'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(statePatch),
          )
          .timeout(const Duration(seconds: 4));
    } catch (error) {
      debugPrint('postStateTo: $error');
      // that star is off or away
    }
  }

  /// Asks one address whether it is a WLED device. Null when nothing WLED answers.
  static Future<FoundStar?> probeHost(String host) async {
    try {
      final response = await http
          .get(Uri.parse('http://$host/json/info'))
          .timeout(const Duration(milliseconds: 1500));
      final info = jsonDecode(utf8.decode(response.bodyBytes));
      if (info is! Map || info['brand'] != 'WLED') return null;
      return (
        host: host,
        name: '${info['name'] ?? 'WLED'}',
        ledCount: ((info['leds'] as Map?)?['count'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      // no warning: a search of the Wi-Fi asks every address, and almost none of them is a star
      return null;
    }
  }

  /// Looks for WLED devices on the Wi-Fi this phone is on, by asking every address
  /// of its own /24 network, a few dozen at a time. Takes up to ten seconds.
  // ponytail: a plain address sweep, so it only sees the phone's own subnet. WLED also
  // announces itself over mDNS (_wled._tcp); use that if stars on other subnets matter.
  static Stream<FoundStar> scanNetwork() async* {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final networks = <String>{};
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        final octets = address.address.split('.');
        final isPrivate = octets[0] == '10' ||
            (octets[0] == '192' && octets[1] == '168') ||
            (octets[0] == '172' && int.parse(octets[1]) >= 16 && int.parse(octets[1]) <= 31);
        if (isPrivate) networks.add(octets.take(3).join('.'));
      }
    }
    for (final network in networks) {
      for (var firstHost = 1; firstHost < 255; firstHost += 40) {
        final answers = await Future.wait([
          for (var host = firstHost; host < firstHost + 40 && host < 255; host++) probeHost('$network.$host'),
        ]);
        for (final found in answers) {
          if (found != null) yield found;
        }
      }
    }
  }

  Future<dynamic> getJson(String path) async {
    final response = await _httpClient
        .get(Uri.parse('http://$host$path'))
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw HttpException('$path returned ${response.statusCode}');
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  /// A file from the star exactly as stored, for backups.
  Future<String> getText(String path) async {
    final response = await _httpClient
        .get(Uri.parse('http://$host$path'))
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw HttpException('$path returned ${response.statusCode}');
    }
    return utf8.decode(response.bodyBytes);
  }

  /// Sends a state change. Answers with the star's full new state when it gives one.
  Future<Map<String, dynamic>?> postState(Map<String, dynamic> statePatch) async {
    final response = await _httpClient
        .post(
          Uri.parse('http://$host/json/state'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({...statePatch, 'v': true}), // v: answer with the state
        )
        .timeout(const Duration(seconds: 8));
    final answer = jsonDecode(utf8.decode(response.bodyBytes));
    return answer is Map<String, dynamic> && answer['seg'] != null ? answer : null;
  }

  /// Changes settings that live in WLED's config, not its state (boot preset, timers, time).
  Future<void> postConfig(Map<String, dynamic> configPatch) async {
    final response = await _httpClient
        .post(
          Uri.parse('http://$host/json/cfg'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(configPatch),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw HttpException('cfg returned ${response.statusCode}');
    }
  }

  /// Stores a small text file on the star (corner setup, a custom palette).
  Future<void> uploadFile(String fileName, String content) async {
    final request = http.MultipartRequest('POST', Uri.parse('http://$host/upload'))
      ..files.add(
        http.MultipartFile.fromString('data', content, filename: '/$fileName'),
      );
    final response = await request.send().timeout(const Duration(seconds: 15));
    await response.stream.drain<void>();
    if (response.statusCode != 200) {
      throw HttpException('upload returned ${response.statusCode}');
    }
  }

  /// Removes a file the app stored on the star.
  Future<void> deleteFile(String fileName) async {
    final response = await _httpClient
        .get(Uri.parse('http://$host/edit?func=delete&path=/$fileName'))
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw HttpException('delete returned ${response.statusCode}');
    }
  }

  /// The websocket streams the LED colours once asked with {"lv":true}, and
  /// announces state changes made elsewhere.
  WebSocketChannel openLiveSocket() =>
      WebSocketChannel.connect(Uri.parse('ws://$host/ws'));

  /// One realtime frame: red, green, blue for every LED from the first. WLED shows
  /// it at once and goes back to its own effect [holdSeconds] after frames stop.
  /// A frame with [holdSeconds] 0 ends realtime at once (checked on WLED 16.0.1).
  Future<void> sendRealtimeFrame(List<int> rgbBytes, {int holdSeconds = 2}) async {
    final socket = _realtimeSocket ??= await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      0,
    );
    final address = _realtimeAddress ??=
        InternetAddress.tryParse(host) ?? (await InternetAddress.lookup(host)).first;
    // DRGB protocol: 2, then the timeout in seconds, then the colours
    socket.send([2, holdSeconds, ...rgbBytes], address, 21324);
  }

  void close() {
    _httpClient.close();
    _realtimeSocket?.close();
  }
}
