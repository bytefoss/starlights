part of 'star.dart';

/// Presets and playlists.
extension StarPresets on StarController {
  Future<void> loadPresets() async {
    try {
      presets = await _client.getJson('/presets.json') as Map<String, dynamic>;
      final starConfig = await _client.getJson('/json/cfg') as Map<String, dynamic>;
      bootPresetId = ((starConfig['def'] as Map)['ps'] as num).toInt();
      isReachable = true;
      unawaited(_writeWidgetData());
    } catch (error) {
      debugPrint('loadPresets: $error');
      isReachable = false;
    }
    _notifyListeners();
  }

  // The home-screen widget and the quick-settings tile work without the app running:
  // they read from here which star to talk to and which presets to offer.
  Future<void> _writeWidgetData() async {
    final preferences = await SharedPreferences.getInstance();
    preferences.setString(widgetHostPref, host);
    preferences.setString(widgetStarNamePref, starName.isEmpty ? 'Star' : starName);
    if (presets.isEmpty) return; // not read yet: keep the presets the widget already has
    preferences.setString(
      widgetPresetsPref,
      jsonEncode([
        for (final entry in visiblePresets.where((entry) => entry.preset['n'] != scheduleOffPresetName).take(9))
          {'id': entry.id, 'name': '${entry.preset['n']}'.trim()},
      ]),
    );
  }

  /// Named presets in the order the star lists them.
  List<({int id, Map<String, dynamic> preset})> get namedPresets => [
    for (final entry in presets.entries)
      if (entry.value is Map && (entry.value as Map)['n'] != null)
        (id: int.parse(entry.key), preset: (entry.value as Map).cast<String, dynamic>()),
  ];

  /// The presets a person made: the same list without the hidden parts of painted looks.
  List<({int id, Map<String, dynamic> preset})> get visiblePresets => [
    for (final entry in namedPresets)
      if (!'${entry.preset['n']}'.startsWith(helperPresetPrefix)) entry,
  ];

  /// The lowest preset number not in use, skipping any in [alsoTaken].
  int _findFreePresetId([Set<int> alsoTaken = const {}]) {
    var presetId = 1;
    while (presets.containsKey('$presetId') || alsoTaken.contains(presetId)) {
      presetId++;
    }
    return presetId;
  }

  /// Gives a preset a new name by saving its own contents again under that name.
  Future<void> renamePreset(int presetId, String newName) async {
    final preset = (presets['$presetId'] as Map).cast<String, dynamic>();
    await postState({...preset, 'n': newName, 'psave': presetId, 'o': true});
    await _reloadPresetsSoon();
  }

  Future<void> applyPreset(int presetId) async {
    final preset = (presets['$presetId'] as Map?)?.cast<String, dynamic>() ?? {};
    paintedColors.clear();
    // A running playlist only stops when a different preset is applied, and applying
    // the preset it is on right now does nothing (seen on WLED 16.0.1). Nudging the
    // speed first makes the star forget which preset it is on.
    if (currentPlaylistId > 0 && presetId == currentPresetId) {
      final firstSegment = segments.first;
      await postState({
        'seg': [
          {'id': firstSegment['id'], 'sx': (firstSegment['sx'] as int) ^ 1},
        ],
      });
    }
    await postState({'ps': presetId});
    // ponytail: WLED often drops painted pixels that arrive in the same step as the
    // segment setup (seen on 16.0.1), so the app sends the pixels again on their own
    // once the preset is in place. Applied from WLED's own UI or at boot, a painted
    // preset can come back blank; a WLED playlist would be the fix.
    final presetSegments = preset['seg'];
    if (presetSegments is! List) return;
    final paintedSegments = [
      for (final segment in presetSegments)
        if (segment is Map && segment['i'] != null) segment,
    ];
    if (paintedSegments.isEmpty) return;
    for (final segment in paintedSegments) {
      // saved as [0, length, background, led, hex, led, hex, ...]
      final pixels = segment['i'] as List;
      for (var pixel = 3; pixel + 1 < pixels.length; pixel += 2) {
        final paintedLed = segment['rev'] == true
            ? (segment['stop'] as int) - 1 - (pixels[pixel] as int)
            : (segment['start'] as int) + (pixels[pixel] as int);
        paintedColors[paintedLed] = pixels[pixel + 1] as String;
      }
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    await postState({
      'seg': [
        for (final segment in paintedSegments)
          {'id': segment['id'], 'frz': true, 'i': segment['i']},
      ],
    });
  }

  Future<void> savePreset(String presetName) async {
    if (paintedColors.isEmpty) {
      await postState({'psave': _findFreePresetId(), 'n': presetName, 'ib': true, 'sb': true});
      await _reloadPresetsSoon();
      return;
    }
    // WLED does not store painted pixels in a normal preset, and drops pixels that
    // arrive in the same step as the segment setup. So a painted look is saved as
    // three presets: the setup, the pixels, and a playlist that applies one then the
    // other and stops. The playlist carries the name; the two parts are hidden.
    // Checked on WLED 16.0.1: applied from any state, the pixels arrive every time.
    final baseId = _findFreePresetId();
    final paintId = _findFreePresetId({baseId});
    final lookId = _findFreePresetId({baseId, paintId});
    // each part as the look keeps it: its place, then either its painted pixels or its effect
    final savedSegments = <Map<String, dynamic>>[];
    for (final segment in activeSegments) {
      final start = segment['start'] as int;
      final stop = segment['stop'] as int;
      final pixels = <dynamic>[];
      paintedColors.forEach((led, hex) {
        if (led >= start && led < stop) {
          pixels..add(segment['rev'] == true ? stop - 1 - led : led - start)..add(hex);
        }
      });
      final place = {'id': segment['id'], 'start': start, 'stop': stop, 'rev': segment['rev']};
      savedSegments.add(
        pixels.isNotEmpty
            ? {...place, 'frz': true, 'i': [0, stop - start, '000000', ...pixels]}
            : {
                ...place,
                'frz': false,
                for (final key in ['fx', 'sx', 'ix', 'pal', 'col']) key: segment[key],
              },
      );
    }
    await postState({
      'psave': baseId,
      'n': '$helperPresetPrefix$presetName setup',
      'o': true,
      'on': true,
      'bri': brightness,
      'seg': [
        for (final segment in savedSegments) {...segment}..remove('i'),
        // segments left over from a finer split would show through
        for (var segmentId = savedSegments.length; segmentId < 16; segmentId++) {'id': segmentId, 'stop': 0},
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await postState({
      'psave': paintId,
      'n': '$helperPresetPrefix$presetName pixels',
      'o': true,
      'seg': [
        for (final segment in savedSegments)
          if (segment['i'] != null) {'id': segment['id'], 'frz': true, 'i': segment['i']},
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await postState({
      'psave': lookId,
      'n': presetName,
      'on': true,
      'o': true,
      'playlist': {
        'ps': [baseId, paintId],
        'dur': [5, 5], // half a second each
        'transition': [0, 0],
        'repeat': 1,
        'end': 0,
      },
    });
    await _reloadPresetsSoon();
  }

  // the star writes presets to flash a moment after it answers
  Future<void> _reloadPresetsSoon() async {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await loadPresets();
  }

  /// Deletes a preset. A painted look takes its two hidden parts with it.
  Future<void> deletePreset(int presetId) async {
    final preset = (presets['$presetId'] as Map?)?.cast<String, dynamic>() ?? {};
    final memberIds = ((preset['playlist'] as Map?)?['ps'] as List?)?.cast<int>() ?? const <int>[];
    for (final memberId in memberIds) {
      final memberName = '${(presets['$memberId'] as Map?)?['n'] ?? ''}';
      if (memberName.startsWith(helperPresetPrefix)) {
        await postState({'pdel': memberId});
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    }
    await postState({'pdel': presetId});
    await _reloadPresetsSoon();
  }

  /// True for a painted look: a playlist made only of hidden parts.
  bool isPaintedLook(Map<String, dynamic> preset) {
    final memberIds = ((preset['playlist'] as Map?)?['ps'] as List?) ?? const [];
    return memberIds.isNotEmpty &&
        memberIds.every((memberId) => '${(presets['$memberId'] as Map?)?['n'] ?? ''}'.startsWith(helperPresetPrefix));
  }

  /// The boot preset lives in WLED's config, not in its state.
  Future<bool> setBootPreset(int presetId) async {
    try {
      await _client.postConfig({
        'def': {'ps': presetId},
      });
    } catch (error) {
      debugPrint('setBootPreset: $error');
      return false;
    }
    await _reloadPresetsSoon();
    return true;
  }

  /// A WLED playlist is itself a preset, so it shows in the preset list and works
  /// for startup and the schedule.
  Future<void> savePlaylist(
    String playlistName,
    List<int> presetIds,
    int stepSeconds, {
    required bool isShuffled,
    int? replacingPresetId,
  }) async {
    await postState({
      'psave': replacingPresetId ?? _findFreePresetId(),
      'n': playlistName,
      'on': true,
      'o': true,
      'playlist': {
        'ps': presetIds,
        'dur': [for (final _ in presetIds) stepSeconds * 10], // WLED counts in tenths of a second
        'transition': [for (final _ in presetIds) 7],
        'repeat': 0, // 0 repeats for ever
        'end': 0,
        'r': isShuffled,
      },
    });
    await _reloadPresetsSoon();
  }
}

/// The schedule: WLED's own timers, the location for sunrise and sunset, and the sleep timer.
extension StarTimers on StarController {
  int get scheduleOffPresetId {
    for (final entry in namedPresets) {
      if (entry.preset['n'] == scheduleOffPresetName) return entry.id;
    }
    return 0;
  }

  /// The schedule is WLED's own timers. Switching off is a timer that applies the
  /// "Schedule off" preset: a WLED timer can only apply a preset.
  Future<StarSchedule> loadSchedule() async {
    await loadPresets();
    final starConfig = await _client.getJson('/json/cfg') as Map<String, dynamic>;
    final starInfo = await _client.getJson('/json/info') as Map<String, dynamic>;
    final offPresetId = scheduleOffPresetId;
    final timers = <StarTimer>[];
    var sunTimerCount = 0;
    for (final timer in ((starConfig['timers'] as Map)['ins'] as List).cast<Map>()) {
      // hour 255 marks WLED's two sun timers, sunrise first and sunset second
      final isSunTimer = timer['hour'] == 255;
      final moment = !isSunTimer
          ? TimerMoment.time
          : sunTimerCount++ == 0
          ? TimerMoment.sunrise
          : TimerMoment.sunset;
      final presetId = (timer['macro'] as num?)?.toInt() ?? 0;
      if (presetId == 0) continue; // an unused slot
      timers.add(
        StarTimer(
          isEnabled: timer['en'] != 0 && timer['en'] != false,
          moment: moment,
          hour: isSunTimer ? 0 : (timer['hour'] as num).toInt(),
          minute: (timer['min'] as num?)?.toInt() ?? 0,
          presetId: presetId,
          isOff: presetId == offPresetId,
          days: (timer['dow'] as num?)?.toInt() ?? StarTimer.everyDay,
          startMonth: ((timer['start'] as Map?)?['mon'] as num?)?.toInt() ?? 1,
          startDay: ((timer['start'] as Map?)?['day'] as num?)?.toInt() ?? 1,
          endMonth: ((timer['end'] as Map?)?['mon'] as num?)?.toInt() ?? 12,
          endDay: ((timer['end'] as Map?)?['day'] as num?)?.toInt() ?? 31,
        ),
      );
    }
    final location = (starConfig['if'] as Map)['ntp'] as Map;
    final starTime = starInfo['time'] as String; // "2026-11-30, 19:12:42"
    return StarSchedule(
      timers: timers,
      hasLocation: (location['lt'] as num?) != 0 || (location['ln'] as num?) != 0,
      starClock: starTime.startsWith('1970') ? '' : starTime.split(', ').last.substring(0, 5),
    );
  }

  Future<bool> saveSchedule(StarSchedule schedule) async {
    var offPresetId = scheduleOffPresetId;
    if (offPresetId == 0 && schedule.timers.any((timer) => timer.isOff)) {
      offPresetId = _findFreePresetId();
      // WLED also acts on what it saves, so saving "off" switches the star off: put it back as it was
      final wasOn = isOn;
      await postState({'psave': offPresetId, 'n': scheduleOffPresetName, 'o': true, 'on': false});
      await postState({'on': wasOn});
    }
    Map<String, dynamic> describeTimer(StarTimer? timer, {int hour = 0}) => {
      'en': timer?.isEnabled == true ? 1 : 0, // WLED ignores true/false here
      'hour': timer?.moment == TimerMoment.time ? timer!.hour : hour,
      'min': timer?.minute ?? 0,
      'macro': timer == null ? 0 : (timer.isOff ? offPresetId : timer.presetId),
      'dow': timer?.days ?? StarTimer.everyDay,
      'start': {'mon': timer?.startMonth ?? 1, 'day': timer?.startDay ?? 1},
      'end': {'mon': timer?.endMonth ?? 12, 'day': timer?.endDay ?? 31},
    };
    final timedTimers = [
      for (final timer in schedule.timers)
        if (timer.moment == TimerMoment.time) timer,
    ];
    StarTimer? findSunTimer(TimerMoment moment) {
      for (final timer in schedule.timers) {
        if (timer.moment == moment) return timer;
      }
      return null;
    }

    try {
      // Timers need the right time: turn on internet time sync and store this phone's offset from UTC.
      // ponytail: a fixed offset, so where clocks change for summer time, save the schedule again afterwards.
      await _client.postConfig({
        'if': {
          'ntp': {'en': true, 'tz': 0, 'offset': DateTime.now().timeZoneOffset.inSeconds},
        },
        'timers': {
          // WLED fills its timers in this order: the eight timed ones (empty slots are sent
          // too, or old timers would stay), then the first hour-255 entry lands on its
          // sunrise timer and the next on its sunset timer
          'ins': [
            for (var slot = 0; slot < maxTimedTimers; slot++)
              describeTimer(slot < timedTimers.length ? timedTimers[slot] : null),
            describeTimer(findSunTimer(TimerMoment.sunrise), hour: 255),
            describeTimer(findSunTimer(TimerMoment.sunset), hour: 255),
          ],
        },
      });
    } catch (error) {
      debugPrint('saveSchedule: $error');
      return false;
    }
    // sets the clock now, without waiting for time sync
    await postState({'time': DateTime.now().millisecondsSinceEpoch ~/ 1000});
    return true;
  }

  /// Tells the star where it is, so it can work out sunset.
  Future<bool> setLocation(double latitude, double longitude) async {
    try {
      await _client.postConfig({
        'if': {
          // two decimals is about a kilometre: plenty for sunset, and no more exact than needed
          'ntp': {'lt': (latitude * 100).round() / 100, 'ln': (longitude * 100).round() / 100},
        },
      });
      return true;
    } catch (error) {
      debugPrint('setLocation: $error');
      return false;
    }
  }

  Future<void> startSleepTimer(int minutes) => postState({
    'nl': {'on': true, 'dur': minutes, 'mode': 1, 'tbri': 0},
  });

  Future<void> cancelSleepTimer() => postState({
    'nl': {'on': false},
  });
}
