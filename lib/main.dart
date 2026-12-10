import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

void main() {
  runApp(const ThabetApp());
}

enum AiSpeed { slow, normal, fast }

class PrefsStore {
  static const MethodChannel _channel =
      MethodChannel('com.bahmad.thabet/bluetooth');

  static Map<String, dynamic> _memoryCache = <String, dynamic>{};

  static Future<File?> _fallbackFile() async {
    try {
      final dir = Directory.systemTemp;
      return File('${dir.path}/bahmad_thabet_prefs.json');
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> load() async {
    try {
      final raw = await _channel
          .invokeMethod<String>('loadPrefs')
          .timeout(const Duration(seconds: 2));
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _memoryCache = Map<String, dynamic>.from(decoded);
          return _memoryCache;
        }
      }
    } catch (_) {}

    try {
      final file = await _fallbackFile();
      if (file != null && await file.exists()) {
        final content = await file.readAsString();
        if (content.isNotEmpty) {
          final decoded = jsonDecode(content);
          if (decoded is Map) {
            _memoryCache = Map<String, dynamic>.from(decoded);
            return _memoryCache;
          }
        }
      }
    } catch (_) {}

    return _memoryCache;
  }

  static Future<void> save(Map<String, dynamic> data) async {
    _memoryCache = Map<String, dynamic>.from(data);
    final encoded = jsonEncode(data);

    try {
      await _channel
          .invokeMethod('savePrefs', {'json': encoded})
          .timeout(const Duration(seconds: 2));
    } catch (_) {}

    try {
      final file = await _fallbackFile();
      if (file != null) {
        await file.writeAsString(encoded, flush: true);
      }
    } catch (_) {}
  }
}

class BtDeviceInfo {
  final String name;
  final String address;

  const BtDeviceInfo({required this.name, required this.address});
}

class BtBridge {
  static const MethodChannel _channel =
      MethodChannel('com.bahmad.thabet/bluetooth');
  static const EventChannel _events =
      EventChannel('com.bahmad.thabet/bluetooth_events');

  static Stream<String>? _lineStream;

  static Stream<String> get lineStream {
    _lineStream ??= _events
        .receiveBroadcastStream()
        .map((event) => event?.toString() ?? '')
        .where((line) => line.isNotEmpty);
    return _lineStream!;
  }

  static Future<bool> requestPermissions() async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('requestPermissions')
          .timeout(const Duration(seconds: 8));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isEnabled() async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('isEnabled')
          .timeout(const Duration(seconds: 4));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openSettings() async {
    try {
      await _channel
          .invokeMethod('openSettings')
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  static Future<List<BtDeviceInfo>> getBondedDevices() async {
    try {
      final raw = await _channel
          .invokeMethod<List<dynamic>>('getBondedDevices')
          .timeout(const Duration(seconds: 5));
      if (raw == null) return [];
      return raw.map((item) {
        final map = Map<String, dynamic>.from(item as Map);
        return BtDeviceInfo(
          name: (map['name'] ?? 'جهاز مقترن').toString(),
          address: (map['address'] ?? '').toString(),
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<bool> startServer() async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('startServer')
          .timeout(const Duration(seconds: 5));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelServer() async {
    try {
      await _channel
          .invokeMethod('cancelServer')
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  static Future<bool> connect(String address) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('connect', {'address': address})
          .timeout(const Duration(seconds: 12));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> sendLine(String line) async {
    try {
      await _channel
          .invokeMethod('send', {'line': line})
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  static Future<void> disconnect() async {
    try {
      await _channel
          .invokeMethod('disconnect')
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}

/// خدمة اللعب أونلاين عبر Firebase Realtime Database (REST API)
/// يمكن تمرير الرابط عبر: --dart-define=THABET_RTDB_URL=https://...firebaseio.com
class OnlineRoomService {
  static const String _configuredUrl = String.fromEnvironment(
    'THABET_RTDB_URL',
    defaultValue: 'https://bahmad-thabet-default-rtdb.firebaseio.com',
  );

  static String get baseUrl {
    final clean = _configuredUrl.trim();
    if (clean.endsWith('/')) {
      return clean.substring(0, clean.length - 1);
    }
    return clean;
  }

  static bool get isConfigured {
    final u = baseUrl;
    return u.startsWith('https://') && !u.contains('YOUR-PROJECT-ID');
  }

  static String generateRoomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = math.Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  static Uri _roomUri(String code) {
    final upper = code.trim().toUpperCase();
    return Uri.parse('$baseUrl/thabet_rooms/$upper.json');
  }

  static Future?> _readRoom(String code) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(_roomUri(code));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return null;
      }
      if (body.isEmpty || body == 'null') return null;
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future?> fetchRoom(String code) =>
      _readRoom(code);

  static Future<bool> _patchRoom(String code, Map<String, dynamic> data) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.patchUrl(_roomUri(code));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(data));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      await resp.drain<void>();
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> createRoom({
    required String code,
    required int hostPlayer,
    required String hostName,
  }) async {
    if (!isConfigured) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    return _patchRoom(code, {
      'code': code.toUpperCase(),
      'hostPlayer': hostPlayer,
      'hostName': hostName,
      'guestJoined': false,
      'guestName': '',
      'status': 'waiting',
      'createdAt': now,
      'updatedAt': now,
      'seq': 0,
      'lastEvent': null,
    });
  }

  static Future?> joinRoom({
    required String code,
    required String guestName,
  }) async {
    if (!isConfigured) return null;
    final room = await _readRoom(code);
    if (room == null) return null;

    final hostPlayer = (room['hostPlayer'] == 2) ? 2 : 1;
    final guestPlayer = 3 - hostPlayer;
    final now = DateTime.now().millisecondsSinceEpoch;

    final ok = await _patchRoom(code, {
      'guestJoined': true,
      'guestName': guestName,
      'status': 'playing',
      'updatedAt': now,
    });
    if (!ok) return null;

    return {
      'guestPlayer': guestPlayer,
      'hostName': (room['hostName'] ?? 'اللاعب الأول').toString(),
    };
  }

  static Future<bool> publishEvent({
    required String code,
    required int nextSeq,
    required Map<String, dynamic> eventPayload,
  }) async {
    if (!isConfigured) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    return _patchRoom(code, {
      'seq': nextSeq,
      'updatedAt': now,
      'lastEvent': {
        'seq': nextSeq,
        'at': now,
        'data': eventPayload,
      },
    });
  }

  static Future<void> leaveRoom(String code) async {
    if (!isConfigured) return;
    await _patchRoom(code, {
      'status': 'left',
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }
}

class SoundFX {
  static final AudioPlayer _player = AudioPlayer();
  static final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(true);

  static bool get isEnabled => enabledNotifier.value;

  static Future<void> setEnabled(bool enabled) async {
    enabledNotifier.value = enabled;
    if (!enabled) {
      try {
        await _player.stop();
      } catch (_) {}
    }
  }

  static Future<void> _playAsset(
    String assetPath,
    SystemSoundType fallback,
  ) async {
    if (!isEnabled) {
      try {
        await _player.stop();
      } catch (_) {}
      return;
    }
    try {
      await _player.stop();
      if (!isEnabled) return;
      await _player.play(AssetSource(assetPath));
    } catch (_) {
      if (isEnabled) {
        SystemSound.play(fallback);
      }
    }
  }

  static Future<void> playPlace([bool? enabled]) async {
    if (!(enabled ?? isEnabled)) return;
    await _playAsset('sounds/place.wav', SystemSoundType.click);
  }

  static Future<void> playMill([bool? enabled]) async {
    if (!(enabled ?? isEnabled)) return;
    await _playAsset('sounds/mill.wav', SystemSoundType.alert);
  }

  static Future<void> playRemove([bool? enabled]) async {
    if (!(enabled ?? isEnabled)) return;
    await _playAsset('sounds/remove.wav', SystemSoundType.click);
  }
}

class BoardTheme {
  final String name;
  final Color background;
  final Color wood;
  final Color lines;
  final Color points;
  final Color accent;

  const BoardTheme({
    required this.name,
    required this.background,
    required this.wood,
    required this.lines,
    required this.points,
    required this.accent,
  });
}

const List<BoardTheme> boardThemes = [
  BoardTheme(
    name: 'الخشبي الكلاسيكي',
    background: Color(0xff2c2d2e),
    wood: Color(0xffdca463),
    lines: Color(0xff5a371c),
    points: Color(0xfffdf6e7),
    accent: Color(0xffe5a95c),
  ),
  BoardTheme(
    name: 'الخشبي الملكي',
    background: Color(0xff1e1b18),
    wood: Color(0xffc99252),
    lines: Color(0xff4a2c16),
    points: Color(0xfffff2d6),
    accent: Color(0xffd6a84f),
  ),
  BoardTheme(
    name: 'المحيط',
    background: Color(0xff1c2229),
    wood: Color(0xff6da5b8),
    lines: Color(0xff1d3c4a),
    points: Color(0xffe6f9ff),
    accent: Color(0xff52b8d4),
  ),
  BoardTheme(
    name: 'الليلي',
    background: Color(0xff201d28),
    wood: Color(0xff8c76a8),
    lines: Color(0xff352647),
    points: Color(0xfff5ecff),
    accent: Color(0xffb592e0),
  ),
  BoardTheme(
    name: 'الرخامي',
    background: Color(0xff25282c),
    wood: Color(0xffb5bcc2),
    lines: Color(0xff3c424a),
    points: Color(0xffffffff),
    accent: Color(0xff9aa6b2),
  ),
];

const List<Color> appBackgrounds = [
  Color(0xffffffff),
  Color(0xff2b2c2d),
  Color(0xff383a3c),
  Color(0xff1b1c1d),
  Color(0xff34271f),
];

class ThabetApp extends StatefulWidget {
  const ThabetApp({super.key});

  @override
  State<ThabetApp> createState() => _ThabetAppState();
}

class _ThabetAppState extends State<ThabetApp> {
  int themeIndex = 0;
  int backgroundIndex = 0;

  bool soundEnabled = true;
  bool vibrationEnabled = true;
  bool showLegalMoves = true;
  AiSpeed aiSpeed = AiSpeed.normal;

  StateSetter? _settingsSheetSetter;

  BoardTheme get theme => boardThemes[themeIndex];
  Color get appBackground => appBackgrounds[backgroundIndex];

  @override
  void initState() {
    super.initState();
    SoundFX.setEnabled(soundEnabled);
    _restoreSavedSettings();
  }

  void _refreshAll() {
    if (mounted) {
      setState(() {});
    }
    _settingsSheetSetter?.call(() {});
  }

  Future<void> _restoreSavedSettings() async {
    final rawSaved = await PrefsStore.load();
    if (!mounted || rawSaved is! Map) return;
    final saved = Map<String, dynamic>.from(rawSaved);
    if (saved.isEmpty) return;

    final nextSound = saved['soundEnabled'] is bool
        ? saved['soundEnabled'] as bool
        : soundEnabled;
    await SoundFX.setEnabled(nextSound);

    if (!mounted) return;
    final tIdx = saved['themeIndex'];
    if (tIdx is int && tIdx >= 0 && tIdx < boardThemes.length) {
      themeIndex = tIdx;
    }
    final bIdx = saved['backgroundIndex'];
    if (bIdx is int && bIdx >= 0 && bIdx < appBackgrounds.length) {
      backgroundIndex = bIdx;
    }
    soundEnabled = nextSound;
    if (saved['vibrationEnabled'] is bool) {
      vibrationEnabled = saved['vibrationEnabled'] as bool;
    }
    if (saved['showLegalMoves'] is bool) {
      showLegalMoves = saved['showLegalMoves'] as bool;
    }
    final speedName = saved['aiSpeed'];
    if (speedName is String) {
      for (final s in AiSpeed.values) {
        if (s.name == speedName) {
          aiSpeed = s;
          break;
        }
      }
    }
    _refreshAll();
  }

  void _persistSettings() {
    unawaited(
      PrefsStore.save({
        'themeIndex': themeIndex,
        'backgroundIndex': backgroundIndex,
        'soundEnabled': soundEnabled,
        'vibrationEnabled': vibrationEnabled,
        'showLegalMoves': showLegalMoves,
        'aiSpeed': aiSpeed.name,
      }),
    );
  }

  void sound() {
    if (soundEnabled && SoundFX.isEnabled) {
      SoundFX.playPlace(true);
    }
  }

  void playPlaceSound() {
    SoundFX.playPlace(soundEnabled && SoundFX.isEnabled);
  }

  void playMillSound() {
    SoundFX.playMill(soundEnabled && SoundFX.isEnabled);
  }

  void playRemoveSound() {
    SoundFX.playRemove(soundEnabled && SoundFX.isEnabled);
  }

  void vibrate() {
    if (vibrationEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  void resetSettings() {
    unawaited(SoundFX.setEnabled(true));
    themeIndex = 0;
    backgroundIndex = 0;
    soundEnabled = true;
    vibrationEnabled = true;
    showLegalMoves = true;
    aiSpeed = AiSpeed.normal;
    _persistSettings();
    _refreshAll();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = ThemeData.estimateBrightnessForColor(appBackground);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ثبّت',
      theme: ThemeData(
        brightness: brightness,
        useMaterial3: true,
        scaffoldBackgroundColor: appBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: theme.accent,
          brightness: brightness,
        ),
      ),
      home: HomePage(
        theme: theme,
        themeIndex: themeIndex,
        appBackground: appBackground,
        backgroundIndex: backgroundIndex,
        onThemeChanged: (v) {
          if (v < 0 || v >= boardThemes.length) return;
          themeIndex = v;
          _persistSettings();
          _refreshAll();
          vibrate();
        },
        onBackgroundChanged: (v) {
          if (v < 0 || v >= appBackgrounds.length) return;
          backgroundIndex = v;
          _persistSettings();
          _refreshAll();
          vibrate();
        },
        soundEnabled: soundEnabled,
        vibrationEnabled: vibrationEnabled,
        showLegalMoves: showLegalMoves,
        aiSpeed: aiSpeed,
        onSoundChanged: (v) {
          unawaited(SoundFX.setEnabled(v));
          soundEnabled = v;
          _persistSettings();
          _refreshAll();
          if (v) {
            SoundFX.playPlace(true);
          }
        },
        onVibrationChanged: (v) {
          vibrationEnabled = v;
          _persistSettings();
          _refreshAll();
          if (v) HapticFeedback.selectionClick();
        },
        onShowLegalMovesChanged: (v) {
          showLegalMoves = v;
          _persistSettings();
          _refreshAll();
          vibrate();
        },
        onAiSpeedChanged: (v) {
          aiSpeed = v;
          _persistSettings();
          _refreshAll();
          vibrate();
        },
        onResetSettings: resetSettings,
        sound: sound,
        playPlaceSound: playPlaceSound,
        playMillSound: playMillSound,
        playRemoveSound: playRemoveSound,
        vibrate: vibrate,
        registerSettingsSheetSetter: (setter) {
          _settingsSheetSetter = setter;
        },
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  final BoardTheme theme;
  final int themeIndex;
  final Color appBackground;
  final int backgroundIndex;

  final ValueChanged<int> onThemeChanged;
  final ValueChanged<int> onBackgroundChanged;

  final bool soundEnabled;
  final bool vibrationEnabled;
  final bool showLegalMoves;
  final AiSpeed aiSpeed;

  final ValueChanged<bool> onSoundChanged;
  final ValueChanged<bool> onVibrationChanged;
  final ValueChanged<bool> onShowLegalMovesChanged;
  final ValueChanged<AiSpeed> onAiSpeedChanged;
  final VoidCallback onResetSettings;

  final VoidCallback sound;
  final VoidCallback playPlaceSound;
  final VoidCallback playMillSound;
  final VoidCallback playRemoveSound;
  final VoidCallback vibrate;
  final ValueChanged<StateSetter?>? registerSettingsSheetSetter;

  const HomePage({
    super.key,
    required this.theme,
    required this.themeIndex,
    required this.appBackground,
    required this.backgroundIndex,
    required this.onThemeChanged,
    required this.onBackgroundChanged,
    required this.soundEnabled,
    required this.vibrationEnabled,
    required this.showLegalMoves,
    required this.aiSpeed,
    required this.onSoundChanged,
    required this.onVibrationChanged,
    required this.onShowLegalMovesChanged,
    required this.onAiSpeedChanged,
    required this.onResetSettings,
    required this.sound,
    required this.playPlaceSound,
    required this.playMillSound,
    required this.playRemoveSound,
    required this.vibrate,
    this.registerSettingsSheetSetter,
  });

  bool get isDark =>
      ThemeData.estimateBrightnessForColor(appBackground) == Brightness.dark;

  Color get textColor => isDark ? Colors.white : Colors.black87;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appBackground,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [
                    appBackground.withOpacity(0.95),
                    const Color(0xff161718),
                  ]
                : [
                    appBackground,
                    appBackground,
                  ],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                const SizedBox(height: 35),
                Container(
                  width: 115,
                  height: 115,
                  decoration: BoxDecoration(
                    color: theme.wood,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: theme.lines, width: 2.5),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(.25),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.grid_4x4_rounded,
                    size: 65,
                    color: theme.lines,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'ثبّت',
                  style: TextStyle(
                    fontSize: 50,
                    fontWeight: FontWeight.bold,
                    color: theme.accent,
                  ),
                ),
                Text(
                  'BAHMAD THABET',
                  style: TextStyle(
                    fontSize: 14,
                    letterSpacing: 4,
                    color: textColor.withOpacity(.7),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'لعبة الذكاء والتحدي',
                  style: TextStyle(
                    fontSize: 16,
                    color: textColor.withOpacity(.7),
                  ),
                ),
                const SizedBox(height: 45),
                _button(
                  context,
                  'العب ضد الكمبيوتر',
                  Icons.smart_toy,
                  () => _chooseDifficulty(context),
                  main: true,
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'لاعبان على نفس الجهاز',
                  Icons.people_alt,
                  () => _start(context, false, 1),
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'العب مع صديق بالبلوتوث',
                  Icons.bluetooth_connected,
                  () => _openBluetoothLobby(context),
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'العب مع صديق أونلاين',
                  Icons.public,
                  () => _openOnlineLobby(context),
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'قواعد اللعبة',
                  Icons.menu_book,
                  () => rules(context),
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'مظهر الطاولة',
                  Icons.palette,
                  () => _themes(context),
                ),
                const SizedBox(height: 13),
                _button(
                  context,
                  'الإعدادات',
                  Icons.settings,
                  () => _settings(context),
                ),
                const SizedBox(height: 40),
                Text(
                  'BAHMAD • 2026',
                  style: TextStyle(
                    color: textColor.withOpacity(.35),
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback action, {
    bool main = false,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: main
          ? FilledButton.icon(
              onPressed: action,
              icon: Icon(icon),
              label: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: theme.accent,
                foregroundColor: Colors.black87,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
            )
          : OutlinedButton.icon(
              onPressed: action,
              icon: Icon(icon, color: theme.accent),
              label: Text(title, style: TextStyle(color: textColor)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: theme.accent.withOpacity(.5)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
            ),
    );
  }

  void _start(
    BuildContext context,
    bool computer,
    int difficulty, {
    bool btActive = false,
    int? btLocalPlayer,
    String? btPeerName,
    bool btIsServer = false,
    bool onlineActive = false,
    String? onlineRoomCode,
    int? onlineLocalPlayer,
    String? onlinePeerName,
    int initialOnlineSeq = 0,
  }) {
    sound();
    vibrate();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GamePage(
          theme: theme,
          appBackground: appBackground,
          computerMode: computer,
          difficulty: difficulty,
          showLegalMoves: showLegalMoves,
          aiSpeed: aiSpeed,
          sound: sound,
          playPlaceSound: playPlaceSound,
          playMillSound: playMillSound,
          playRemoveSound: playRemoveSound,
          vibrate: vibrate,
          btActive: btActive,
          btLocalPlayer: btLocalPlayer,
          btPeerName: btPeerName,
          btIsServer: btIsServer,
          onlineActive: onlineActive,
          onlineRoomCode: onlineRoomCode,
          onlineLocalPlayer: onlineLocalPlayer,
          onlinePeerName: onlinePeerName,
          initialOnlineSeq: initialOnlineSeq,
        ),
      ),
    );
  }

  void _openBluetoothLobby(BuildContext context) {
    sound();
    vibrate();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff2b2c2e),
      builder: (ctx) => BluetoothLobbySheet(
        theme: theme,
        onConnected: (localPlayer, peerName, {required bool isServer}) {
          if (!ctx.mounted) return;
          Navigator.pop(ctx);
          if (!context.mounted) return;
          _start(
            context,
            false,
            1,
            btActive: true,
            btLocalPlayer: localPlayer,
            btPeerName: peerName,
            btIsServer: isServer,
          );
        },
      ),
    );
  }

  void _openOnlineLobby(BuildContext context) {
    sound();
    vibrate();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff2b2c2e),
      builder: (ctx) => OnlineLobbySheet(
        theme: theme,
        onConnected: (roomCode, localPlayer, peerName, initialSeq) {
          if (!ctx.mounted) return;
          Navigator.pop(ctx);
          if (!context.mounted) return;
          _start(
            context,
            false,
            1,
            onlineActive: true,
            onlineRoomCode: roomCode,
            onlineLocalPlayer: localPlayer,
            onlinePeerName: peerName,
            initialOnlineSeq: initialSeq,
          );
        },
      ),
    );
  }

  void _chooseDifficulty(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xff2b2c2e),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'اختر مستوى الكمبيوتر',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: theme.accent,
                ),
              ),
              const SizedBox(height: 15),
              _difficultyTile(ctx, context, 'سهل', 'مناسب للمبتدئين', 1),
              _difficultyTile(ctx, context, 'متوسط', 'تحدٍّ متوازن', 2),
              _difficultyTile(ctx, context, 'صعب', 'خصم أكثر ذكاءً', 3),
            ],
          ),
        ),
      ),
    );
  }

  Widget _difficultyTile(
    BuildContext sheetContext,
    BuildContext homeContext,
    String title,
    String subtitle,
    int level,
  ) {
    return ListTile(
      leading: Icon(Icons.smart_toy, color: theme.accent),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.white70)),
      onTap: () {
        Navigator.pop(sheetContext);
        _start(homeContext, true, level);
      },
    );
  }

  void _themes(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xff2b2c2e),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                'اختر مظهر الطاولة',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: theme.accent,
                ),
              ),
            ),
            for (int i = 0; i < boardThemes.length; i++)
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: boardThemes[i].wood,
                  child: Icon(Icons.palette, color: boardThemes[i].lines),
                ),
                title: Text(
                  boardThemes[i].name,
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: themeIndex == i
                    ? Icon(Icons.check_circle, color: theme.accent)
                    : null,
                onTap: () {
                  onThemeChanged(i);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _interactiveOnOffBox({
    required bool enabled,
    required ValueChanged<bool> onChanged,
  }) {
    const orangeSquareColor = Color(0xfff59e0b);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(true),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: enabled ? orangeSquareColor : const Color(0xff383a3c),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: enabled ? Colors.white : Colors.white24,
                width: enabled ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (enabled) ...[
                  const Icon(
                    Icons.check,
                    size: 13,
                    color: Colors.black87,
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  'ON',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: enabled ? Colors.black87 : Colors.white60,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(false),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: !enabled ? orangeSquareColor : const Color(0xff383a3c),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: !enabled ? Colors.white : Colors.white24,
                width: !enabled ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!enabled) ...[
                  const Icon(
                    Icons.check,
                    size: 13,
                    color: Colors.black87,
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  'OFF',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: !enabled ? Colors.black87 : Colors.white60,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _toggleSettingRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required StateSetter setSheet,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          _interactiveOnOffBox(
            enabled: value,
            onChanged: (next) {
              onChanged(next);
              setSheet(() {});
            },
          ),
        ],
      ),
    );
  }

  void _settings(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff2b2c2e),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheet) {
          registerSettingsSheetSetter?.call(setSheet);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'إعدادات اللعبة',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _toggleSettingRow(
                    title: 'الأصوات',
                    value: soundEnabled,
                    onChanged: onSoundChanged,
                    setSheet: setSheet,
                  ),
                  _toggleSettingRow(
                    title: 'الاهتزاز',
                    value: vibrationEnabled,
                    onChanged: onVibrationChanged,
                    setSheet: setSheet,
                  ),
                  _toggleSettingRow(
                    title: 'إظهار الحركات المتاحة',
                    value: showLegalMoves,
                    onChanged: onShowLegalMovesChanged,
                    setSheet: setSheet,
                  ),
                  const Divider(color: Colors.white24),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      'سرعة الكمبيوتر',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final entry in const [
                        (AiSpeed.slow, 'هادئ'),
                        (AiSpeed.normal, 'عادي'),
                        (AiSpeed.fast, 'سريع'),
                      ])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                onAiSpeedChanged(entry.$1);
                                setSheet(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                  horizontal: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: aiSpeed == entry.$1
                                      ? const Color(0xfff59e0b)
                                      : const Color(0xff383a3c),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: aiSpeed == entry.$1
                                        ? Colors.white
                                        : Colors.white24,
                                    width: aiSpeed == entry.$1 ? 1.6 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (aiSpeed == entry.$1) ...[
                                      const Icon(
                                        Icons.check,
                                        size: 15,
                                        color: Colors.black87,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Text(
                                      entry.$2,
                                      style: TextStyle(
                                        color: aiSpeed == entry.$1
                                            ? Colors.black87
                                            : Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const Divider(color: Colors.white24),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      'مظهر الطاولة',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (int i = 0; i < boardThemes.length; i++)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            onThemeChanged(i);
                            setSheet(() {});
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: boardThemes[i].wood,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: themeIndex == i
                                    ? Colors.white
                                    : boardThemes[i].lines,
                                width: themeIndex == i ? 2.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (themeIndex == i) ...[
                                  Icon(
                                    Icons.check_circle,
                                    size: 16,
                                    color: boardThemes[i].lines,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Text(
                                  boardThemes[i].name,
                                  style: TextStyle(
                                    color: boardThemes[i].lines,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      'خلفية الطاولة',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 12,
                    children: List.generate(
                      appBackgrounds.length,
                      (i) {
                        final isSelectedBg = backgroundIndex == i;
                        final bgIsLight =
                            ThemeData.estimateBrightnessForColor(
                                  appBackgrounds[i],
                                ) ==
                                Brightness.light;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            onBackgroundChanged(i);
                            setSheet(() {});
                          },
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: appBackgrounds[i],
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelectedBg
                                    ? const Color(0xfff59e0b)
                                    : Colors.white38,
                                width: isSelectedBg ? 3 : 1.2,
                              ),
                            ),
                            child: isSelectedBg
                                ? Icon(
                                    Icons.check,
                                    color: bgIsLight
                                        ? Colors.black87
                                        : Colors.white,
                                    size: 22,
                                  )
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        onResetSettings();
                        setSheet(() {});
                      },
                      icon: const Icon(Icons.restore),
                      label: const Text('استعادة الإعدادات الافتراضية'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      registerSettingsSheetSetter?.call(null);
    });
  }

  void rules(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff2b2c2e),
        title: Text('قواعد ثبّت', style: TextStyle(color: theme.accent)),
        content: const SingleChildScrollView(
          child: Text(
            '• لكل لاعب 12 حجرًا.\n\n'
            '• يتناوب اللاعبان في وضع الأحجار.\n\n'
            '• لا توجد إزالة أثناء الرص.\n\n'
            '• بعد انتهاء الرص، يزيل كل لاعب حجرًا واحدًا حسب الأولوية.\n\n'
            '• بعد الإزالة الأولى لا نفحص الفوز بسبب انعدام الحركات.\n\n'
            '• بعد الإزالة الثانية نفحص حركات اللاعب الأول.\n\n'
            '• إذا لم يجد اللاعب الأول أي حركة، يفوز اللاعب الثاني.\n\n'
            '• الثبّت هو ثلاثة أحجار على خط أفقي أو عمودي.\n\n'
            '• الحركة إلى نقطة فارغة متصلة فقط.\n\n'
            '• عند تكوين ثبّت جديد، تزال قطعة من الخصم.\n\n'
            '• يمكن إزالة أي حجر من أحجار الخصم.\n\n'
            '• تنتهي اللعبة أيضاً عندما يتبقى لأحد الطرفين حجران فقط ويكون خاسراً، أو إذا تعذر تحريك أحجاره.',
            style: TextStyle(height: 1.6, color: Colors.white),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }
}

class OnlineLobbySheet extends StatefulWidget {
  final BoardTheme theme;
  final void Function(
    String roomCode,
    int localPlayer,
    String peerName,
    int initialSeq,
  ) onConnected;

  const OnlineLobbySheet({
    super.key,
    required this.theme,
    required this.onConnected,
  });

  @override
  State<OnlineLobbySheet> createState() => _OnlineLobbySheetState();
}

class _OnlineLobbySheetState extends State<OnlineLobbySheet> {
  final TextEditingController _nameController =
      TextEditingController(text: 'لاعب');
  final TextEditingController _codeController = TextEditingController();

  bool _creating = false;
  bool _joining = false;
  bool _waitingForGuest = false;
  String? _createdCode;
  int _hostPlayer = 1;
  Timer? _waitPollTimer;
  String _statusText =
      'أنشئ غرفة جديدة وأرسل الرمز لصديقك، أو أدخل رمز الغرفة للانضمام.';

  @override
  void dispose() {
    _waitPollTimer?.cancel();
    if (_waitingForGuest && _createdCode != null) {
      unawaited(OnlineRoomService.leaveRoom(_createdCode!));
    }
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _createRoom(int side) async {
    if (_creating || _joining || !mounted) return;
    if (!OnlineRoomService.isConfigured) {
      setState(() {
        _statusText =
            'يرجى ضبط رابط قاعدة بيانات Firebase عبر THABET_RTDB_URL لتفعيل الأونلاين.';
      });
      return;
    }

    final code = OnlineRoomService.generateRoomCode();
    final myName = _nameController.text.trim().isEmpty
        ? 'اللاعب المضيف'
        : _nameController.text.trim();

    setState(() {
      _creating = true;
      _hostPlayer = side;
      _createdCode = code;
      _statusText = 'جارٍ إنشاء الغرفة $code...';
    });

    final ok = await OnlineRoomService.createRoom(
      code: code,
      hostPlayer: side,
      hostName: myName,
    );
    if (!mounted) return;

    if (!ok) {
      setState(() {
        _creating = false;
        _createdCode = null;
        _statusText =
            'تعذر إنشاء الغرفة. تحقق من الاتصال بالإنترنت وإعدادات قاعدة البيانات.';
      });
      return;
    }

    setState(() {
      _creating = false;
      _waitingForGuest = true;
      _statusText =
          'تم إنشاء الغرفة ($code). أرسل الرمز لصديقك؛ جارٍ انتظار دخوله...';
    });

    _waitPollTimer?.cancel();
    _waitPollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || !_waitingForGuest || _createdCode == null) return;
      final room = await OnlineRoomService.fetchRoom(_createdCode!);
      if (!mounted || room == null) return;
      final joined = room['guestJoined'] == true;
      if (joined) {
        _waitPollTimer?.cancel();
        _waitingForGuest = false;
        final peerName = (room['guestName'] ?? 'صديقك').toString().trim();
        final seq = (room['seq'] is int) ? room['seq'] as int : 0;
        widget.onConnected(
          _createdCode!,
          _hostPlayer,
          peerName.isEmpty ? 'صديقك' : peerName,
          seq,
        );
      }
    });
  }

  Future<void> _cancelCreatedRoom() async {
    _waitPollTimer?.cancel();
    final code = _createdCode;
    setState(() {
      _waitingForGuest = false;
      _createdCode = null;
      _statusText = 'تم إلغاء الغرفة.';
    });
    if (code != null) {
      await OnlineRoomService.leaveRoom(code);
    }
  }

  Future<void> _joinRoom() async {
    if (_creating || _joining || !mounted) return;
    if (!OnlineRoomService.isConfigured) {
      setState(() {
        _statusText =
            'يرجى ضبط رابط قاعدة بيانات Firebase عبر THABET_RTDB_URL لتفعيل الأونلاين.';
      });
      return;
    }

    final code = _codeController.text.trim().toUpperCase();
    if (code.length < 4) {
      setState(() {
        _statusText = 'أدخل رمز الغرفة الصحيح أولاً.';
      });
      return;
    }

    final myName = _nameController.text.trim().isEmpty
        ? 'اللاعب الضيف'
        : _nameController.text.trim();

    setState(() {
      _joining = true;
      _statusText = 'جارٍ الانضمام إلى الغرفة $code...';
    });

    final info = await OnlineRoomService.joinRoom(
      code: code,
      guestName: myName,
    );
    if (!mounted) return;

    if (info == null) {
      setState(() {
        _joining = false;
        _statusText = 'لم يتم العثور على الغرفة أو تعذر الاتصال بها.';
      });
      return;
    }

    final guestPlayer = (info['guestPlayer'] as int?) ?? 2;
    final hostName = (info['hostName'] as String?) ?? 'صديقك';
    setState(() => _joining = false);
    widget.onConnected(code, guestPlayer, hostName, 0);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'اللعب أونلاين مع صديق',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: widget.theme.accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _statusText,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'اسمك في الغرفة',
                  labelStyle: const TextStyle(color: Colors.white70),
                  filled: true,
                  fillColor: Colors.white.withOpacity(.06),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (_waitingForGuest && _createdCode != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: widget.theme.accent.withOpacity(.5),
                    ),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'رمز الغرفة للمشاركة:',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        _createdCode!,
                        style: TextStyle(
                          color: widget.theme.accent,
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      CircularProgressIndicator(color: widget.theme.accent),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _cancelCreatedRoom,
                        icon: const Icon(Icons.close, color: Colors.white70),
                        label: const Text(
                          'إلغاء الغرفة',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'إنشاء غرفة جديدة',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: (_creating || _joining)
                                  ? null
                                  : () => _createRoom(1),
                              icon: const Icon(Icons.add_circle_outline),
                              label: const Text('غرفة (أبيض)'),
                              style: FilledButton.styleFrom(
                                backgroundColor: widget.theme.accent,
                                foregroundColor: Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: (_creating || _joining)
                                  ? null
                                  : () => _createRoom(2),
                              icon: const Icon(
                                Icons.add_circle_outline,
                                color: Colors.white,
                              ),
                              label: const Text(
                                'غرفة (أسود)',
                                style: TextStyle(color: Colors.white),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white38),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeController,
                        textCapitalization: TextCapitalization.characters,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                        decoration: InputDecoration(
                          hintText: 'رمز الغرفة (مثال: A7K9P2)',
                          hintStyle: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                            letterSpacing: 0,
                          ),
                          filled: true,
                          fillColor: Colors.white.withOpacity(.06),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: (_creating || _joining) ? null : _joinRoom,
                      style: FilledButton.styleFrom(
                        backgroundColor: widget.theme.accent,
                        foregroundColor: Colors.black87,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 15,
                        ),
                      ),
                      child: const Text('انضمام'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class BluetoothLobbySheet extends StatefulWidget {
  final BoardTheme theme;
  final void Function(int localPlayer, String peerName, {required bool isServer})
      onConnected;

  const BluetoothLobbySheet({
    super.key,
    required this.theme,
    required this.onConnected,
  });

  @override
  State<BluetoothLobbySheet> createState() => _BluetoothLobbySheetState();
}

class _BluetoothLobbySheetState extends State<BluetoothLobbySheet> {
  List<BtDeviceInfo> _bondedDevices = [];
  bool _loading = true;
  bool _connecting = false;
  bool _waitingForPeer = false;
  int _serverRole = 1;
  StreamSubscription<String>? _waitSub;
  String _infoText =
      'تأكد من اقتران الجهازين عبر إعدادات البلوتوث في الهاتف أولاً.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _initBluetooth();
      }
    });
  }

  @override
  void dispose() {
    _waitSub?.cancel();
    if (_waitingForPeer) {
      unawaited(BtBridge.cancelServer());
    }
    super.dispose();
  }

  Future<void> _initBluetooth() async {
    if (!mounted) return;
    _waitSub?.cancel();
    if (_waitingForPeer) {
      await BtBridge.cancelServer();
    }
    if (!mounted) return;

    setState(() {
      _loading = true;
      _waitingForPeer = false;
      _infoText = 'جارٍ التحقق من حالة البلوتوث...';
    });

    await BtBridge.requestPermissions();
    if (!mounted) return;

    final enabled = await BtBridge.isEnabled();
    if (!mounted) return;

    if (!enabled) {
      setState(() {
        _bondedDevices = [];
        _loading = false;
        _infoText =
            'البلوتوث متوقف حالياً. فعّل البلوتوث من إعدادات الهاتف ثم اضغط على زر التحديث.';
      });
      return;
    }

    final devices = await BtBridge.getBondedDevices();
    if (!mounted) return;

    setState(() {
      _bondedDevices = devices;
      _loading = false;
      _infoText =
          'اختر «انتظار اتصال صديق» أو اختر جهاز صديقك من الأجهزة المقترنة:';
    });
  }

  Future<void> _startWaitForFriend({int localPlayer = 1}) async {
    if (_connecting || !mounted) return;
    _waitSub?.cancel();
    _serverRole = localPlayer;

    setState(() {
      _waitingForPeer = true;
      _infoText =
          'بانتظار اتصال صديقك (${localPlayer == 1 ? 'أبيض' : 'أسود'})...';
    });

    _waitSub = BtBridge.lineStream.listen((line) {
      if (!mounted) return;
      if (line == '__BT_CLIENT_CONNECTED__') {
        _waitSub?.cancel();
        _waitingForPeer = false;
        unawaited(
          BtBridge.sendLine(
            jsonEncode({'t': 'role', 'p': 3 - _serverRole}),
          ),
        );
        widget.onConnected(_serverRole, 'صديقك', isServer: true);
      }
    });

    final started = await BtBridge.startServer();
    if (!mounted) return;

    if (!started) {
      _waitSub?.cancel();
      setState(() {
        _waitingForPeer = false;
        _infoText =
            'تعذر فتح وضع الانتظار. تأكد من تفعيل البلوتوث وصلاحيات الأجهزة القريبة.';
      });
    }
  }

  Future<void> _stopWaitForFriend() async {
    _waitSub?.cancel();
    await BtBridge.cancelServer();
    if (!mounted) return;
    setState(() {
      _waitingForPeer = false;
      _infoText =
          'اختر «انتظار اتصال صديق» أو اختر جهاز صديقك من الأجهزة المقترنة:';
    });
  }

  Future<void> _connectToDevice(
    BtDeviceInfo device, {
    required int localPlayer,
  }) async {
    if (_connecting || _waitingForPeer || !mounted) return;
    setState(() {
      _connecting = true;
      _infoText = 'جارٍ الاتصال بـ ${device.name}...';
    });

    final ok = await BtBridge.connect(device.address);
    if (!mounted) return;

    if (ok) {
      unawaited(
        BtBridge.sendLine(
          jsonEncode({'t': 'role', 'p': 3 - localPlayer}),
        ),
      );
      widget.onConnected(localPlayer, device.name, isServer: false);
    } else {
      setState(() {
        _connecting = false;
        _infoText =
            'تعذر الاتصال بالجهاز. تأكد أن الصديق ضغط «انتظار اتصال صديق» وأن البلوتوث مفعّل في الهاتفين.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: _connecting ? null : _initBluetooth,
                  icon: Icon(Icons.refresh, color: widget.theme.accent),
                  tooltip: 'تحديث الأجهزة',
                ),
                Text(
                  'اللعب بالبلوتوث',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: widget.theme.accent,
                  ),
                ),
                IconButton(
                  onPressed: _connecting ? null : BtBridge.openSettings,
                  icon: const Icon(
                    Icons.settings_bluetooth,
                    color: Colors.white70,
                  ),
                  tooltip: 'إعدادات البلوتوث',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _infoText,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 14),
            if (!_loading && !_connecting) ...[
              if (_waitingForPeer)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: widget.theme.accent.withOpacity(.45),
                    ),
                  ),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: widget.theme.accent),
                      const SizedBox(height: 10),
                      const Text(
                        'الجهاز في وضع الاستقبال وينتظر دخول صديقك...',
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _stopWaitForFriend,
                        icon: const Icon(Icons.close, color: Colors.white70),
                        label: const Text(
                          'إلغاء الانتظار',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'انتظار اتصال صديق (الطرف المستقبل)',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () =>
                                  _startWaitForFriend(localPlayer: 1),
                              icon: const Icon(Icons.bluetooth_searching),
                              label: const Text('انتظار (أبيض)'),
                              style: FilledButton.styleFrom(
                                backgroundColor: widget.theme.accent,
                                foregroundColor: Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _startWaitForFriend(localPlayer: 2),
                              icon: const Icon(
                                Icons.bluetooth_searching,
                                color: Colors.white,
                              ),
                              label: const Text(
                                'انتظار (أسود)',
                                style: TextStyle(color: Colors.white),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white38),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
            ],
            if (_loading || _connecting)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: CircularProgressIndicator(color: widget.theme.accent),
              )
            else if (_bondedDevices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: OutlinedButton.icon(
                  onPressed: BtBridge.openSettings,
                  icon: Icon(Icons.bluetooth, color: widget.theme.accent),
                  label: const Text(
                    'فتح إعدادات البلوتوث للاقتران',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _bondedDevices.length,
                  separatorBuilder: (_, __) =>
                      const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (context, index) {
                    final d = _bondedDevices[index];
                    return ListTile(
                      leading: Icon(
                        Icons.phone_android,
                        color: widget.theme.accent,
                      ),
                      title: Text(
                        d.name,
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        d.address,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          FilledButton(
                            onPressed: _waitingForPeer
                                ? null
                                : () => _connectToDevice(d, localPlayer: 1),
                            style: FilledButton.styleFrom(
                              backgroundColor: widget.theme.accent,
                              foregroundColor: Colors.black87,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: const Text('أبيض'),
                          ),
                          OutlinedButton(
                            onPressed: _waitingForPeer
                                ? null
                                : () => _connectToDevice(d, localPlayer: 2),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white38),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: const Text('أسود'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FlyingStone {
  final int player;
  final Offset startOffset;
  final Offset endOffset;

  const _FlyingStone({
    required this.player,
    required this.startOffset,
    required this.endOffset,
  });
}

class GamePage extends StatefulWidget {
  final BoardTheme theme;
  final Color appBackground;
  final bool computerMode;
  final int difficulty;
  final bool showLegalMoves;
  final AiSpeed aiSpeed;
  final VoidCallback sound;
  final VoidCallback playPlaceSound;
  final VoidCallback playMillSound;
  final VoidCallback playRemoveSound;
  final VoidCallback vibrate;
  final bool btActive;
  final int? btLocalPlayer;
  final String? btPeerName;
  final bool btIsServer;
  final bool onlineActive;
  final String? onlineRoomCode;
  final int? onlineLocalPlayer;
  final String? onlinePeerName;
  final int initialOnlineSeq;

  const GamePage({
    super.key,
    required this.theme,
    required this.appBackground,
    required this.computerMode,
    required this.difficulty,
    required this.showLegalMoves,
    required this.aiSpeed,
    required this.sound,
    required this.playPlaceSound,
    required this.playMillSound,
    required this.playRemoveSound,
    required this.vibrate,
    this.btActive = false,
    this.btLocalPlayer,
    this.btPeerName,
    this.btIsServer = false,
    this.onlineActive = false,
    this.onlineRoomCode,
    this.onlineLocalPlayer,
    this.onlinePeerName,
    this.initialOnlineSeq = 0,
  });

  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage>
    with SingleTickerProviderStateMixin {
  static int nextStarter = 1;

  final List<Offset> points = const [
    Offset(65 / 600, 65 / 600),
    Offset(300 / 600, 65 / 600),
    Offset(535 / 600, 65 / 600),
    Offset(535 / 600, 300 / 600),
    Offset(535 / 600, 535 / 600),
    Offset(300 / 600, 535 / 600),
    Offset(65 / 600, 535 / 600),
    Offset(65 / 600, 300 / 600),
    Offset(145 / 600, 145 / 600),
    Offset(300 / 600, 145 / 600),
    Offset(455 / 600, 145 / 600),
    Offset(455 / 600, 300 / 600),
    Offset(455 / 600, 455 / 600),
    Offset(300 / 600, 455 / 600),
    Offset(145 / 600, 455 / 600),
    Offset(145 / 600, 300 / 600),
    Offset(225 / 600, 225 / 600),
    Offset(300 / 600, 225 / 600),
    Offset(375 / 600, 225 / 600),
    Offset(375 / 600, 300 / 600),
    Offset(375 / 600, 375 / 600),
    Offset(300 / 600, 375 / 600),
    Offset(225 / 600, 375 / 600),
    Offset(225 / 600, 300 / 600),
  ];

  late final List<List<int>> edges;
  late final List<List<int>> near;
  late final List<List<int>> mills;

  late final AnimationController _flyController;
  _FlyingStone? _flyingStone;
  double _currentBoardSize = 320;

  List<int> board = List.filled(24, 0);
  List<List<int>> history = [];

  late int starter;
  late int turn;
  late int _syncedLocalPlayer;

  int whitePlaced = 0;
  int blackPlaced = 0;
  int phase = 0;

  int? selected;
  int? pendingRemoval;
  int? winner;
  int? firstMill;
  int? initialFirstRemover;
  int? hintDestination;

  bool initialRemovalPhase = false;
  bool firstInitialRemovalDone = false;
  bool paused = false;
  bool showHint = false;
  bool replayMode = false;
  bool gameOverSheetShown = false;

  bool millCelebration = false;
  List<int> highlightedMill = [];
  Timer? millTimer;

  int replayIndex = 0;
  int seconds = 0;

  Timer? clock;
  Timer? aiTimer;

  StreamSubscription<String>? _btSub;
  bool _btConnected = false;

  Timer? _onlinePollTimer;
  int _onlineSeq = 0;
  bool _onlineConnected = false;

  String status = '';
  String winReason = '';

  bool get isBluetoothMode => widget.btActive;
  bool get isOnlineMode => widget.onlineActive;
  int get localBtPlayer => _syncedLocalPlayer;

  bool get isMyTurnInBluetooth {
    if (!isBluetoothMode) return true;
    final activeActor = pendingRemoval ?? turn;
    return activeActor == localBtPlayer;
  }

  bool get isMyTurnInOnline {
    if (!isOnlineMode) return true;
    final activeActor = pendingRemoval ?? turn;
    return activeActor == localBtPlayer;
  }

  int get playerCount => board.where((v) => v == 1).length;
  int get computerCount => board.where((v) => v == 2).length;

  int stoneCount(int p) => board.where((v) => v == p).length;

  String playerName(int p) => p == 1 ? 'الأبيض' : 'الأسود';

  Duration get _aiDelay {
    switch (widget.aiSpeed) {
      case AiSpeed.slow:
        return const Duration(milliseconds: 1050);
      case AiSpeed.fast:
        return const Duration(milliseconds: 350);
      case AiSpeed.normal:
        return const Duration(milliseconds: 650);
    }
  }

  @override
  void initState() {
    super.initState();
    _syncedLocalPlayer =
        widget.onlineLocalPlayer ?? widget.btLocalPlayer ?? 1;
    _onlineSeq = widget.initialOnlineSeq;
    starter = (isBluetoothMode || isOnlineMode) ? 1 : nextStarter;
    turn = starter;
    status = isOnlineMode
        ? 'أونلاين (${playerName(localBtPlayer)}) • دور ${playerName(turn)}'
        : isBluetoothMode
            ? 'متصل بالبلوتوث (${playerName(localBtPlayer)}) • دور ${playerName(turn)}'
            : 'دور ${playerName(turn)}: ضع حجرًا';

    _flyController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addStatusListener((statusAnim) {
        if (statusAnim == AnimationStatus.completed && mounted) {
          setState(() => _flyingStone = null);
          widget.playPlaceSound();
          widget.vibrate();
        }
      });

    edges = [];
    for (int r = 0; r < 3; r++) {
      final b = r * 8;
      for (int i = 0; i < 8; i++) {
        edges.add([b + i, b + (i + 1) % 8]);
      }
    }

    for (final i in [1, 3, 5, 7]) {
      edges.add([i, 8 + i]);
      edges.add([8 + i, 16 + i]);
    }

    near = List.generate(24, (_) => []);
    for (final e in edges) {
      near[e[0]].add(e[1]);
      near[e[1]].add(e[0]);
    }

    mills = _createMills();

    if (isBluetoothMode) {
      _setupBluetoothListener();
    }
    if (isOnlineMode) {
      _setupOnlinePolling();
    }

    clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !paused && winner == null && !replayMode) {
        setState(() => seconds++);
      }
    });

    _scheduleComputer();
  }

  void _setupBluetoothListener() {
    _btConnected = true;
    _btSub = BtBridge.lineStream.listen((rawLine) {
      if (!mounted) return;
      if (rawLine == '__BT_CLIENT_CONNECTED__') return;
      if (rawLine == '__BT_DISCONNECTED__') {
        setState(() {
          _btConnected = false;
          status = 'انقطع اتصال البلوتوث مع الصديق';
        });
        widget.vibrate();
        return;
      }
      _handleBluetoothMessage(rawLine);
    });
  }

  void _sendBluetoothAction(Map<String, dynamic> payload) {
    if (!isBluetoothMode || !_btConnected) return;
    unawaited(BtBridge.sendLine(jsonEncode(payload)));
  }

  void _handleBluetoothMessage(String raw) {
    if (!mounted) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final type = map['t'] as String?;
      if (type == 'role') {
        final assigned = map['p'];
        if (assigned == 1 || assigned == 2) {
          setState(() {
            _syncedLocalPlayer = assigned as int;
            status =
                'متصل بالبلوتوث (${playerName(_syncedLocalPlayer)}) • دور ${playerName(turn)}';
          });
        }
      } else if (type == 'place') {
        final idx = map['i'] as int;
        _placeStone(idx, fromRemote: true);
      } else if (type == 'move') {
        final from = map['f'] as int;
        final to = map['to'] as int;
        _moveStone(from, to, fromRemote: true);
      } else if (type == 'remove') {
        final idx = map['i'] as int;
        _removeStone(idx, fromRemote: true);
      } else if (type == 'restart') {
        _restart(fromRemote: true);
      }
    } catch (_) {}
  }

  void _setupOnlinePolling() {
    final code = widget.onlineRoomCode;
    if (code == null || code.isEmpty) return;
    _onlineConnected = true;

    _onlinePollTimer?.cancel();
    _onlinePollTimer = Timer.periodic(const Duration(milliseconds: 900), (_) async {
      if (!mounted || !isOnlineMode) return;
      final room = await OnlineRoomService.fetchRoom(code);
      if (!mounted || room == null) return;

      final roomStatus = room['status']?.toString() ?? '';
      if (roomStatus == 'left') {
        if (_onlineConnected) {
          setState(() {
            _onlineConnected = false;
            status = 'غادر صديقك غرفة اللعب أونلاين';
          });
          widget.vibrate();
        }
        return;
      }

      if (!_onlineConnected) {
        setState(() => _onlineConnected = true);
      }

      final remoteSeq = (room['seq'] is int) ? room['seq'] as int : 0;
      if (remoteSeq > _onlineSeq && room['lastEvent'] is Map) {
        final lastMap = Map<String, dynamic>.from(room['lastEvent'] as Map);
        final evSeq = (lastMap['seq'] is int) ? lastMap['seq'] as int : remoteSeq;
        if (evSeq > _onlineSeq && lastMap['data'] is Map) {
          _onlineSeq = evSeq;
          final dataMap = Map<String, dynamic>.from(lastMap['data'] as Map);
          _applyRemoteEventMap(dataMap);
        }
      }
    });
  }

  void _sendOnlineAction(Map<String, dynamic> payload) {
    if (!isOnlineMode) return;
    final code = widget.onlineRoomCode;
    if (code == null || code.isEmpty) return;
    _onlineSeq += 1;
    final seqToSend = _onlineSeq;
    unawaited(
      OnlineRoomService.publishEvent(
        code: code,
        nextSeq: seqToSend,
        eventPayload: payload,
      ),
    );
  }

  void _applyRemoteEventMap(Map<String, dynamic> map) {
    if (!mounted) return;
    final type = map['t'] as String?;
    if (type == 'place') {
      final idx = map['i'] as int;
      _placeStone(idx, fromRemote: true);
    } else if (type == 'move') {
      final from = map['f'] as int;
      final to = map['to'] as int;
      _moveStone(from, to, fromRemote: true);
    } else if (type == 'remove') {
      final idx = map['i'] as int;
      _removeStone(idx, fromRemote: true);
    } else if (type == 'restart') {
      _restart(fromRemote: true);
    }
  }

  void _finishGame(int winPlayer, String reason, String statusText) {
    winner = winPlayer;
    phase = 2;
    pendingRemoval = null;
    selected = null;
    showHint = false;
    hintDestination = null;
    winReason = reason;
    status = statusText;
    aiTimer?.cancel();

    if (!gameOverSheetShown && mounted) {
      gameOverSheetShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && winner != null && !replayMode) {
          _showGameOverDialog();
        }
      });
    }
  }

  bool _checkTwoStoneLossRule({bool checkFirstPlayerOnly = false}) {
    if (phase == 0 || initialRemovalPhase) return false;

    if (checkFirstPlayerOnly && initialFirstRemover != null) {
      final first = initialFirstRemover!;
      if (stoneCount(first) <= 2) {
        final winPlayer = 3 - first;
        _finishGame(
          winPlayer,
          'تبقّى لـ ${playerName(first)} حجران فقط',
          'فاز ${playerName(winPlayer)}! تبقّى لـ ${playerName(first)} حجران فقط.',
        );
        return true;
      }
      return false;
    }

    for (final p in [1, 2]) {
      if (stoneCount(p) <= 2) {
        final winPlayer = 3 - p;
        _finishGame(
          winPlayer,
          'تبقّى لـ ${playerName(p)} حجران فقط',
          'فاز ${playerName(winPlayer)}! تبقّى لـ ${playerName(p)} حجران فقط.',
        );
        return true;
      }
    }
    return false;
  }

  void _showGameOverDialog() {
    if (winner == null) return;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff2b2c2e),
        title: Row(
          children: [
            Icon(Icons.emoji_events, color: widget.theme.accent),
            const SizedBox(width: 8),
            Text(
              'فاز ${playerName(winner!)}!',
              style: TextStyle(color: widget.theme.accent),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'السبب: $winReason',
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 8),
            Text(
              'الوقت المستغرق: ${_formatTime()}',
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _replay();
            },
            child: const Text('إعادة العرض'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.pop(context);
            },
            child: const Text('الرئيسية'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _restart();
            },
            style: FilledButton.styleFrom(
              backgroundColor: widget.theme.accent,
              foregroundColor: Colors.black87,
            ),
            child: const Text('مباراة جديدة'),
          ),
        ],
      ),
    );
  }

  void _launchStoneFromCenter(int player, int targetIndex) {
    final size = _currentBoardSize;
    final startOffset = Offset(size * 0.5, size * (player == 1 ? 1.12 : -0.12));
    final endOffset = Offset(
      points[targetIndex].dx * size,
      points[targetIndex].dy * size,
    );

    _flyingStone = _FlyingStone(
      player: player,
      startOffset: startOffset,
      endOffset: endOffset,
    );
    _flyController.forward(from: 0.0);
  }

  List<List<int>> _createMills() {
    final result = <List<int>>[];
    for (int r = 0; r < 3; r++) {
      final b = r * 8;
      result.addAll([
        [b, b + 1, b + 2],
        [b + 2, b + 3, b + 4],
        [b + 4, b + 5, b + 6],
        [b + 6, b + 7, b],
      ]);
    }

    for (final i in [1, 3, 5, 7]) {
      result.add([i, 8 + i, 16 + i]);
    }

    return result;
  }

  bool hasMill(int index, int p) {
    return mills.any(
      (m) => m.contains(index) && m.every((i) => board[i] == p),
    );
  }

  bool formsMill(int index, int p) => hasMill(index, p);

  List<int>? _getMill(int index, int p) {
    for (final m in mills) {
      if (m.contains(index) && m.every((i) => board[i] == p)) {
        return m;
      }
    }
    return null;
  }

  void _celebrateMill(int index, int player) {
    final formed = _getMill(index, player);
    if (formed == null) return;

    millTimer?.cancel();
    setState(() {
      highlightedMill = List<int>.from(formed);
      millCelebration = true;
    });

    widget.playMillSound();
    widget.vibrate();

    millTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      setState(() {
        millCelebration = false;
        highlightedMill.clear();
      });
    });
  }

  bool hasMove(int p) {
    for (int i = 0; i < 24; i++) {
      if (board[i] == p && near[i].any((n) => board[n] == 0)) {
        return true;
      }
    }
    return false;
  }

  List<int> legalDestinations(int from) {
    return near[from].where((i) => board[i] == 0).toList();
  }

  int _totalAvailableMovesFor(int p) {
    int count = 0;
    for (int i = 0; i < 24; i++) {
      if (board[i] == p) {
        for (final n in near[i]) {
          if (board[n] == 0) count++;
        }
      }
    }
    return count;
  }

  int _mobileStonesCount(int p) {
    int mobile = 0;
    for (int i = 0; i < 24; i++) {
      if (board[i] == p && near[i].any((n) => board[n] == 0)) {
        mobile++;
      }
    }
    return mobile;
  }

  bool _opponentThreatensMillNextTurn() {
    for (int i = 0; i < 24; i++) {
      if (board[i] != 1) continue;
      for (final n in near[i]) {
        if (board[n] != 0) continue;
        board[i] = 0;
        board[n] = 1;
        final threatens = hasMill(n, 1);
        board[i] = 1;
        board[n] = 0;
        if (threatens) return true;
      }
    }
    return false;
  }

  int _countCompletedMillsFor(int p) {
    int count = 0;
    for (final m in mills) {
      if (m.every((i) => board[i] == p)) count++;
    }
    return count;
  }

  int _countAlmostMillsFor(int p) {
    int count = 0;
    for (final m in mills) {
      int own = 0;
      int empty = 0;
      for (final i in m) {
        if (board[i] == p) {
          own++;
        } else if (board[i] == 0) {
          empty++;
        }
      }
      if (own == 2 && empty == 1) count++;
    }
    return count;
  }

  double _evaluateRobaFormation(int p, {bool isPlacement = false}) {
    double score = 0.0;
    for (int center = 0; center < 24; center++) {
      final neighbors = near[center];
      if (neighbors.length < 4) continue;

      int ownAdj = 0;
      int emptyAdj = 0;
      int ownMillAdj = 0;

      for (final n in neighbors) {
        if (board[n] == p) {
          ownAdj++;
          if (hasMill(n, p)) ownMillAdj++;
        } else if (board[n] == 0) {
          emptyAdj++;
        }
      }

      if (ownAdj >= 3) {
        score += ownAdj * 28.0;
        if (ownAdj >= 4) {
          score += 78.0;
          if (board[center] == 3 - p) {
            score += 64.0;
          } else if (board[center] == 0) {
            score += 50.0;
          }
          if (emptyAdj >= 1 || ownMillAdj >= 1) {
            score += 42.0;
          }
        }
      }

      if (p == 2 && ownAdj >= 3) {
        score *= isPlacement ? 1.45 : 1.15;
      }
    }
    return score;
  }

  double _evaluateRotatorAndForkPotential(
    int p, {
    required bool includePlacementPrep,
  }) {
    double score = 0.0;
    int reachableMillTargets = 0;
    int replaceableStones = 0;

    for (int from = 0; from < 24; from++) {
      if (board[from] != p) continue;

      int millReadyNeighbors = 0;
      for (final n in near[from]) {
        if (board[n] != 0) continue;
        board[from] = 0;
        board[n] = p;
        final makesNow = hasMill(n, p);
        board[from] = p;
        board[n] = 0;

        if (makesNow) {
          millReadyNeighbors++;
          reachableMillTargets++;
          score += 58.0;

          for (final n2 in near[n]) {
            if (board[n2] == 0 && n2 != from) {
              board[n] = p;
              board[n2] = 0;
              for (final backTarget in near[n2]) {
                if (backTarget == n ||
                    (board[backTarget] == 0 && backTarget != n2)) {
                  board[n2] = 0;
                  board[backTarget] = p;
                  if (hasMill(backTarget, p)) {
                    score += 98.0;
                  }
                  board[backTarget] = 0;
                }
              }
              board[n] = 0;
            }
          }
        }
      }

      if (millReadyNeighbors >= 1) {
        score += 30.0 * millReadyNeighbors;
      }

      for (final adj in near[from]) {
        if (board[adj] == 0) {
          for (final m in mills) {
            if (m.contains(from) && m.contains(adj)) {
              replaceableStones++;
              score += 18.0;
            }
          }
        }
      }
    }

    if (reachableMillTargets >= 2) {
      score += 72.0 * (reachableMillTargets - 1);
    }
    if (replaceableStones >= 2) {
      score += 30.0;
    }

    score += _evaluateRobaFormation(p, isPlacement: includePlacementPrep);

    if (includePlacementPrep) {
      int openMillLines = 0;
      for (final m in mills) {
        int own = 0;
        int empty = 0;
        int emptyIdx = -1;
        for (final idx in m) {
          if (board[idx] == p) {
            own++;
          } else if (board[idx] == 0) {
            empty++;
            emptyIdx = idx;
          }
        }
        if (own == 2 && empty == 1 && emptyIdx != -1) {
          openMillLines++;
          score += 30.0;
          for (final adj in near[emptyIdx]) {
            if (board[adj] == 0) {
              score += 15.0;
              for (final m2 in mills) {
                if (!m2.contains(emptyIdx) && m2.contains(adj)) {
                  int own2 = 0;
                  for (final k in m2) {
                    if (board[k] == p) own2++;
                  }
                  if (own2 >= 1) score += 18.0;
                }
              }
            }
          }
        }
      }
      if (openMillLines >= 2) {
        score += 40.0;
      }
    }

    return score;
  }

  double _evaluateOpponentDawarDisruption(
    List<int> beforeSnapshot,
    double beforeOppDawar,
  ) {
    final afterOppDawar =
        _evaluateRotatorAndForkPotential(1, includePlacementPrep: false);
    double disruption = (beforeOppDawar - afterOppDawar) * 1.4;

    if (beforeOppDawar > 0) {
      for (int i = 0; i < 24; i++) {
        if (beforeSnapshot[i] == 1 && hasMill(i, 1)) {
          for (final adj in near[i]) {
            if (board[adj] == 2) {
              disruption += 42.0;
            }
          }
        }
      }
      if (afterOppDawar >= beforeOppDawar && disruption <= 0) {
        disruption -= 48.0;
      }
    }
    return disruption;
  }

  double _evaluateEncirclement(int aiPlayer) {
    final opp = 3 - aiPlayer;
    double score = 0.0;

    int oppMobility = 0;
    int trappedStones = 0;
    int lowMobilityStones = 0;

    for (int i = 0; i < 24; i++) {
      if (board[i] == opp) {
        int freeAdj = 0;
        for (final n in near[i]) {
          if (board[n] == 0) freeAdj++;
        }
        oppMobility += freeAdj;
        if (freeAdj == 0) {
          trappedStones++;
          score += 54.0;
        } else if (freeAdj == 1) {
          lowMobilityStones++;
          score += 25.0;
        } else {
          score -= freeAdj * 4.5;
        }
      } else if (board[i] == 0) {
        int touchesOpp = 0;
        int touchesAi = 0;
        for (final n in near[i]) {
          if (board[n] == opp) touchesOpp++;
          if (board[n] == aiPlayer) touchesAi++;
        }
        if (touchesOpp > 0 && touchesAi > 0) {
          score += touchesOpp * 11.5;
        }
      }
    }

    score += trappedStones * 32.0;
    score += lowMobilityStones * 10.5;
    score -= oppMobility * 3.5;
    return score;
  }

  double _evaluatePositionForPlacement(
    int candidateIndex, {
    required List<int> beforeSnapshot,
    required double beforeOppDawar,
  }) {
    double score = 0.0;

    if (hasMill(candidateIndex, 2)) {
      score += 62.0;
    }

    board[candidateIndex] = 1;
    final oppMillHere = hasMill(candidateIndex, 1);
    board[candidateIndex] = 2;
    if (oppMillHere) {
      score += 76.0;
    }

    int baitRisk = 0;
    for (int oi = 0; oi < 24; oi++) {
      if (board[oi] != 0) continue;
      board[oi] = 1;
      if (hasMill(oi, 1)) baitRisk++;
      board[oi] = 0;
    }
    score -= baitRisk * 30.0;

    int oppSelfTrapBonus = 0;
    for (int oi = 0; oi < 24; oi++) {
      if (board[oi] == 1) {
        int freeNeighbors = 0;
        for (final n in near[oi]) {
          if (board[n] == 0) freeNeighbors++;
        }
        if (freeNeighbors <= 1) oppSelfTrapBonus += 18;
      }
    }
    score += oppSelfTrapBonus.toDouble();

    score += _countAlmostMillsFor(2) * 16.0;
    score -= _countAlmostMillsFor(1) * 21.0;

    score += _evaluateRotatorAndForkPotential(2, includePlacementPrep: true);
    score -=
        _evaluateRotatorAndForkPotential(1, includePlacementPrep: true) * 1.05;
    score += _evaluateOpponentDawarDisruption(beforeSnapshot, beforeOppDawar);

    score += _evaluateEncirclement(2) * 1.05;

    int freeNeighbors = 0;
    for (final n in near[candidateIndex]) {
      if (board[n] == 0) freeNeighbors++;
    }
    score += freeNeighbors * 3.5;

    return score;
  }

  double _evaluatePositionForMove(
    int from,
    int to, {
    required List<int> beforeSnapshot,
    required double beforeOppDawar,
  }) {
    double score = 0.0;

    final oppAlmostMills = _countAlmostMillsFor(1);
    final oppMoves = _totalAvailableMovesFor(1);
    final bool oppThreateningMill =
        oppAlmostMills > 0 || _opponentThreatensMillNextTurn();
    final bool oppUnderTrap = oppMoves <= 3;

    if (hasMill(to, 2)) {
      score += oppThreateningMill ? 170.0 : 130.0;
    }

    if (oppUnderTrap && !oppThreateningMill) {
      score += _evaluateEncirclement(2) * 1.8;
      score += _evaluateRotatorAndForkPotential(2, includePlacementPrep: true) *
          0.95;
    } else if (oppThreateningMill) {
      score += _evaluateRotatorAndForkPotential(2, includePlacementPrep: true) *
          1.7;
      score += _evaluateEncirclement(2) * 1.1;
    } else {
      score += _evaluateRotatorAndForkPotential(2, includePlacementPrep: true) *
          1.35;
      score += _evaluateEncirclement(2) * 1.35;
    }

    final aiCountNow = stoneCount(2);
    final oppCountNow = stoneCount(1);
    if (aiCountNow <= 5 && oppCountNow - aiCountNow >= 2) {
      score -= (oppCountNow - aiCountNow) * 55.0;
    }

    final aiMobile = _mobileStonesCount(2);
    final aiMovesAfter = _totalAvailableMovesFor(2);
    if (aiMobile <= 1) {
      score -= 240.0;
    } else {
      score += aiMobile * 16.0;
    }
    score += aiMovesAfter * 4.5;

    if (oppMoves == 0) {
      score += 500.0;
    } else if (oppMoves <= 2) {
      score += 95.0;
    }

    if (oppCountNow <= 2) {
      score += 600.0;
    } else if (oppCountNow == 3) {
      score += 35.0;
    }

    score -=
        _evaluateRotatorAndForkPotential(1, includePlacementPrep: true) * 1.1;
    score += _evaluateOpponentDawarDisruption(beforeSnapshot, beforeOppDawar);

    int oppImmediateMillThreats = 0;
    for (int oi = 0; oi < 24; oi++) {
      if (board[oi] != 1) continue;
      for (final on in near[oi]) {
        if (board[on] != 0) continue;
        board[oi] = 0;
        board[on] = 1;
        if (hasMill(on, 1)) oppImmediateMillThreats++;
        board[oi] = 1;
        board[on] = 0;
      }
    }
    score -= oppImmediateMillThreats * 82.0;

    score += _countCompletedMillsFor(2) * 24.0;

    return score;
  }

  void _saveHistory() {
    history.add(List.from(board));
  }

  void _scheduleComputer() {
    aiTimer?.cancel();
    if (!widget.computerMode ||
        isBluetoothMode ||
        isOnlineMode ||
        turn != 2 ||
        winner != null ||
        paused ||
        replayMode) {
      return;
    }

    aiTimer = Timer(_aiDelay, () {
      if (!mounted || paused || turn != 2 || winner != null) return;
      _computerMove();
    });
  }

  void _computerMove() {
    if (pendingRemoval == 2) {
      _computerRemove();
      return;
    }
    if (pendingRemoval == 1 || winner != null) return;

    if (phase == 0) {
      _computerPlace();
    } else if (phase == 1) {
      _computerMoveStone();
    }
  }

  void _computerPlace() {
    final options = <int>[];
    for (int i = 0; i < 24; i++) {
      if (board[i] == 0) options.add(i);
    }

    if (options.isEmpty) return;

    options.shuffle();
    int chosen = options.first;

    if (widget.difficulty == 1) {
      for (final i in options) {
        board[i] = 2;
        final makes = formsMill(i, 2);
        board[i] = 0;
        if (makes) {
          chosen = i;
          break;
        }
      }
    } else if (widget.difficulty == 2) {
      final beforeSnapshot = List<int>.from(board);
      final beforeOppDawar =
          _evaluateRotatorAndForkPotential(1, includePlacementPrep: false);
      double bestScore = -double.infinity;
      for (final i in options) {
        board[i] = 2;
        double s = _evaluatePositionForPlacement(
              i,
              beforeSnapshot: beforeSnapshot,
              beforeOppDawar: beforeOppDawar,
            ) *
            0.78;
        board[i] = 0;
        if (s > bestScore) {
          bestScore = s;
          chosen = i;
        }
      }
    } else {
      final beforeSnapshot = List<int>.from(board);
      final beforeOppDawar =
          _evaluateRotatorAndForkPotential(1, includePlacementPrep: false);
      double bestScore = -double.infinity;
      for (final i in options) {
        board[i] = 2;
        double s = _evaluatePositionForPlacement(
          i,
          beforeSnapshot: beforeSnapshot,
          beforeOppDawar: beforeOppDawar,
        );

        double worstReply = 0.0;
        for (int j = 0; j < 24; j++) {
          if (board[j] != 0) continue;
          board[j] = 1;
          if (hasMill(j, 1)) {
            worstReply -= 48.0;
          }
          board[j] = 0;
        }
        s += worstReply * 0.65;
        board[i] = 0;

        if (s > bestScore) {
          bestScore = s;
          chosen = i;
        }
      }
    }

    setState(() {
      board[chosen] = 2;
      blackPlaced++;
      _launchStoneFromCenter(2, chosen);

      if (hasMill(chosen, 2)) {
        if (firstMill == null) firstMill = 2;
        _celebrateMill(chosen, 2);
      } else {
        widget.playPlaceSound();
      }

      _saveHistory();
      _afterPlacement();
    });
  }

  void _computerMoveStone() {
    final moves = <List<int>>[];
    for (int i = 0; i < 24; i++) {
      if (board[i] == 2) {
        for (final n in near[i]) {
          if (board[n] == 0) moves.add([i, n]);
        }
      }
    }

    if (moves.isEmpty) {
      setState(() {
        _finishGame(
          1,
          'الكمبيوتر لا يملك حركة متاحة',
          'فاز الأبيض! الكمبيوتر لا يملك حركة.',
        );
      });
      return;
    }

    final beforeSnapshot = List<int>.from(board);
    final beforeOppDawar =
        _evaluateRotatorAndForkPotential(1, includePlacementPrep: false);

    moves.sort((a, b) {
      board[a[0]] = 0;
      board[a[1]] = 2;
      final prioA = (hasMill(a[1], 2) ? 160.0 : 0.0) +
          _evaluateRotatorAndForkPotential(2, includePlacementPrep: false) +
          _evaluateOpponentDawarDisruption(beforeSnapshot, beforeOppDawar);
      board[a[0]] = 2;
      board[a[1]] = 0;

      board[b[0]] = 0;
      board[b[1]] = 2;
      final prioB = (hasMill(b[1], 2) ? 160.0 : 0.0) +
          _evaluateRotatorAndForkPotential(2, includePlacementPrep: false) +
          _evaluateOpponentDawarDisruption(beforeSnapshot, beforeOppDawar);
      board[b[0]] = 2;
      board[b[1]] = 0;

      return prioB.compareTo(prioA);
    });

    List<int> chosen = moves.first;

    if (widget.difficulty == 1) {
      for (final move in moves) {
        board[move[0]] = 0;
        board[move[1]] = 2;
        final makes = hasMill(move[1], 2);
        board[move[0]] = 2;
        board[move[1]] = 0;

        if (makes) {
          chosen = move;
          break;
        }
      }
    } else if (widget.difficulty == 2) {
      double bestScore = -double.infinity;
      for (final move in moves) {
        board[move[0]] = 0;
        board[move[1]] = 2;
        final s = _evaluatePositionForMove(
              move[0],
              move[1],
              beforeSnapshot: beforeSnapshot,
              beforeOppDawar: beforeOppDawar,
            ) *
            0.82;
        board[move[0]] = 2;
        board[move[1]] = 0;

        if (s > bestScore) {
          bestScore = s;
          chosen = move;
        }
      }
    } else {
      double bestScore = -double.infinity;
      for (final move in moves) {
        board[move[0]] = 0;
        board[move[1]] = 2;
        double s = _evaluatePositionForMove(
          move[0],
          move[1],
          beforeSnapshot: beforeSnapshot,
          beforeOppDawar: beforeOppDawar,
        );

        double worstOppResponse = 0.0;
        for (int oi = 0; oi < 24; oi++) {
          if (board[oi] != 1) continue;
          for (final on in near[oi]) {
            if (board[on] != 0) continue;
            board[oi] = 0;
            board[on] = 1;
            double oppVal = 0.0;
            if (hasMill(on, 1)) oppVal += 105.0;
            oppVal +=
                _evaluateRotatorAndForkPotential(1, includePlacementPrep: false) *
                    0.85;
            if (oppVal > worstOppResponse) worstOppResponse = oppVal;
            board[oi] = 1;
            board[on] = 0;
          }
        }
        s -= worstOppResponse * 0.8;

        board[move[0]] = 2;
        board[move[1]] = 0;

        if (s > bestScore) {
          bestScore = s;
          chosen = move;
        }
      }
    }

    setState(() {
      board[chosen[0]] = 0;
      board[chosen[1]] = 2;
      _saveHistory();

      if (hasMill(chosen[1], 2)) {
        pendingRemoval = 2;
        status = 'الكمبيوتر كوّن ثبّت!';
        _celebrateMill(chosen[1], 2);
      } else {
        widget.playPlaceSound();
        _endTurn();
      }
    });

    _scheduleComputer();
  }

  double _scoreRemovalTarget(int idx, {required bool isEarlyGame}) {
    double rScore = 0.0;

    if (!hasMill(idx, 1)) {
      rScore += 45.0;
    } else {
      rScore -= 25.0;
    }

    bool wouldBecomeOpponentMill = false;
    for (final m in mills) {
      if (!m.contains(idx)) continue;
      int own = 0;
      int empty = 0;
      for (final k in m) {
        if (board[k] == 1) own++;
        if (board[k] == 0) empty++;
      }
      if (own == 2 && empty == 1) {
        rScore += 54.0;
      } else if (own >= 1) {
        rScore += 10.0 * own;
      }
    }

    for (int oi = 0; oi < 24; oi++) {
      if (oi == idx || board[oi] != 1) continue;
      for (final on in near[oi]) {
        if (on == idx || board[on] != 0) continue;
        board[oi] = 0;
        board[on] = 1;
        if (hasMill(on, 1)) {
          wouldBecomeOpponentMill = true;
          rScore += 58.0;
        }
        board[oi] = 1;
        board[on] = 0;
      }
    }
    if (wouldBecomeOpponentMill) {
      rScore += 22.0;
    }

    board[idx] = 0;
    int aiImmediateMillMovesAfter = 0;
    int aiOpenLinesAfter = 0;

    final oppThreatAfter =
        _evaluateRotatorAndForkPotential(1, includePlacementPrep: true);
    rScore -= oppThreatAfter * 0.45;

    int oppMobileStonesAfter = 0;
    int oppTotalMovesAfter = 0;
    for (int oi = 0; oi < 24; oi++) {
      if (board[oi] == 1) {
        int freeN = 0;
        for (final n in near[oi]) {
          if (board[n] == 0) freeN++;
        }
        if (freeN > 0) oppMobileStonesAfter++;
        oppTotalMovesAfter += freeN;
      }
    }
    if (oppTotalMovesAfter > 0 &&
        oppMobileStonesAfter == 1 &&
        oppTotalMovesAfter <= 2) {
      rScore -= 40.0;
    }

    rScore += _evaluateRobaFormation(2, isPlacement: isEarlyGame) * 0.7;

    for (final m in mills) {
      int aiCount = 0;
      int emptyCount = 0;
      int oppCount = 0;
      for (final k in m) {
        if (board[k] == 2) aiCount++;
        if (board[k] == 0) emptyCount++;
        if (board[k] == 1) oppCount++;
      }
      if (aiCount == 2 && emptyCount == 1 && oppCount == 0) {
        aiOpenLinesAfter++;
        rScore += isEarlyGame ? 68.0 : 44.0;
      }
    }

    for (int from = 0; from < 24; from++) {
      if (board[from] != 2) continue;
      for (final to in near[from]) {
        if (board[to] != 0) continue;
        board[from] = 0;
        board[to] = 2;
        if (hasMill(to, 2)) {
          aiImmediateMillMovesAfter++;
          rScore += isEarlyGame ? 82.0 : 58.0;
        }
        board[from] = 2;
        board[to] = 0;
      }
    }

    if (isEarlyGame && (aiImmediateMillMovesAfter > 0 || aiOpenLinesAfter > 0)) {
      rScore += 42.0;
    }

    board[idx] = 1;

    int freeAdj = 0;
    for (final n in near[idx]) {
      if (board[n] == 0) freeAdj++;
    }
    rScore += freeAdj * 4.0;

    return rScore;
  }

  void _computerRemove() {
    final targets = <int>[];
    for (int i = 0; i < 24; i++) {
      if (board[i] == 1) targets.add(i);
    }

    if (targets.isEmpty) {
      setState(() => _endTurn());
      return;
    }

    int target = targets.first;
    final bool isEarlyGame = initialRemovalPhase || history.length <= 26;

    if (widget.difficulty == 1) {
      target = targets.firstWhere(
        (i) => !hasMill(i, 1),
        orElse: () => targets.first,
      );
    } else {
      double bestRemoveScore = -double.infinity;
      for (final idx in targets) {
        final rScore = _scoreRemovalTarget(idx, isEarlyGame: isEarlyGame);
        if (rScore > bestRemoveScore) {
          bestRemoveScore = rScore;
          target = idx;
        }
      }
    }

    setState(() {
      board[target] = 0;
      pendingRemoval = null;
      widget.playRemoveSound();
      _saveHistory();
      _afterRemoval(2);
    });
  }

  void _afterPlacement() {
    if (whitePlaced == 12 && blackPlaced == 12) {
      phase = 1;
      initialRemovalPhase = true;
      firstInitialRemovalDone = false;

      initialFirstRemover = firstMill ?? starter;
      pendingRemoval = initialFirstRemover;
      turn = initialFirstRemover!;

      status = 'انتهى الرص. ${playerName(turn)} يزيل حجرًا من الخصم.';
      _scheduleComputer();
    } else {
      turn = 3 - turn;
      status = 'دور ${playerName(turn)}: ضع حجرًا';
      _scheduleComputer();
    }
  }

  void _afterRemoval(int remover) {
    if (initialRemovalPhase) {
      if (!firstInitialRemovalDone) {
        firstInitialRemovalDone = true;
        final next = 3 - remover;
        turn = next;
        pendingRemoval = next;

        status = '${playerName(next)} يجب أن يزيل حجرًا من الخصم.';
        _scheduleComputer();
        return;
      }

      initialRemovalPhase = false;
      firstInitialRemovalDone = false;
      pendingRemoval = null;

      turn = initialFirstRemover!;

      if (_checkTwoStoneLossRule(checkFirstPlayerOnly: true)) {
        return;
      }

      if (board.every((v) => v != turn) || !hasMove(turn)) {
        _finishGame(
          3 - turn,
          'اللاعب الأول لا يملك حركة متاحة',
          'فاز ${playerName(3 - turn)}! اللاعب الأول لا يملك حركة متاحة.',
        );
        return;
      }

      status = 'اكتملت الإزالتان. دور ${playerName(turn)} للتحريك.';
      _scheduleComputer();
      return;
    }

    if (_checkTwoStoneLossRule()) {
      return;
    }

    if (board.every((v) => v != 3 - remover)) {
      _finishGame(
        remover,
        'تمت إزالة جميع أحجار الخصم',
        'فاز ${playerName(remover)}!',
      );
      return;
    }

    turn = 3 - remover;
    _checkNextTurn();
    _scheduleComputer();
  }

  void _removeStone(int index, {bool fromRemote = false}) {
    if (pendingRemoval == null) return;
    if (board[index] != 3 - pendingRemoval!) return;
    final remover = pendingRemoval!;

    setState(() {
      board[index] = 0;
      pendingRemoval = null;
      _saveHistory();
      _afterRemoval(remover);
    });

    if (!fromRemote) {
      _sendBluetoothAction({'t': 'remove', 'i': index});
      _sendOnlineAction({'t': 'remove', 'i': index});
    }

    widget.playRemoveSound();
    widget.vibrate();
  }

  void _endTurn() {
    if (_checkTwoStoneLossRule()) {
      return;
    }
    turn = 3 - turn;
    selected = null;
    showHint = false;
    hintDestination = null;
    _checkNextTurn();
    _scheduleComputer();
  }

  void _checkNextTurn() {
    selected = null;
    if (_checkTwoStoneLossRule()) {
      return;
    }

    if (board.every((v) => v != turn)) {
      _finishGame(
        3 - turn,
        'لا توجد أحجار متبقية للخصم',
        'فاز ${playerName(3 - turn)}!',
      );
      return;
    }

    if (!hasMove(turn)) {
      _finishGame(
        3 - turn,
        'لا توجد حركات متاحة',
        'فاز ${playerName(3 - turn)}! لا توجد حركات متاحة.',
      );
      return;
    }

    status = 'دور ${playerName(turn)}: اسحب حجرًا';
  }

  void _placeStone(int index, {bool fromRemote = false}) {
    if (board[index] != 0) return;
    final currentPlayer = turn;
    setState(() {
      board[index] = currentPlayer;

      if (currentPlayer == 1) {
        whitePlaced++;
      } else {
        blackPlaced++;
      }

      _launchStoneFromCenter(currentPlayer, index);

      if (hasMill(index, currentPlayer)) {
        if (firstMill == null) firstMill = currentPlayer;
        _celebrateMill(index, currentPlayer);
      } else {
        widget.playPlaceSound();
      }

      _saveHistory();
      _afterPlacement();
    });

    if (!fromRemote) {
      _sendBluetoothAction({'t': 'place', 'i': index});
      _sendOnlineAction({'t': 'place', 'i': index});
    }

    widget.vibrate();
  }

  void _moveStone(int from, int to, {bool fromRemote = false}) {
    if (board[from] != turn || board[to] != 0) return;
    if (!near[from].contains(to)) return;
    setState(() {
      board[from] = 0;
      board[to] = turn;
      selected = null;
      showHint = false;
      hintDestination = null;

      _saveHistory();

      if (hasMill(to, turn)) {
        pendingRemoval = turn;
        status = 'ثبّت! اختر حجرًا من ${playerName(3 - turn)} لإزالته.';
        _celebrateMill(to, turn);
      } else {
        widget.playPlaceSound();
        _endTurn();
      }
    });

    if (!fromRemote) {
      _sendBluetoothAction({'t': 'move', 'f': from, 'to': to});
      _sendOnlineAction({'t': 'move', 'f': from, 'to': to});
    }

    widget.vibrate();
  }

  void _tapNode(int index) {
    if (paused || winner != null || replayMode) return;
    if (widget.computerMode && turn == 2) return;
    if (isBluetoothMode && !isMyTurnInBluetooth) return;
    if (isOnlineMode && !isMyTurnInOnline) return;
    if (pendingRemoval != null) {
      widget.vibrate();
      _removeStone(index);
      return;
    }

    if (phase == 0) {
      widget.vibrate();

      if (board[index] == 0) {
        _placeStone(index);
      }
    } else if (phase == 1) {
      if (board[index] == turn) {
        setState(() {
          selected = selected == index ? null : index;
          showHint = false;
          hintDestination = null;
        });
        widget.playPlaceSound();
        widget.vibrate();
      } else if (selected != null &&
          board[index] == 0 &&
          near[selected!].contains(index)) {
        _moveStone(selected!, index);
      }
    }
  }

  void _dragMove(int from, int to) {
    if (paused || winner != null || replayMode) return;
    if (widget.computerMode && turn == 2) return;
    if (isBluetoothMode && !isMyTurnInBluetooth) return;
    if (isOnlineMode && !isMyTurnInOnline) return;
    if (pendingRemoval != null || phase != 1) return;
    if (board[from] != turn || board[to] != 0) return;
    if (!near[from].contains(to)) return;
    _moveStone(from, to);
  }

  void _restart({bool fromRemote = false}) {
    aiTimer?.cancel();
    millTimer?.cancel();
    _flyController.stop();
    setState(() {
      _flyingStone = null;
      starter = (isBluetoothMode || isOnlineMode) ? 1 : (3 - starter);
      nextStarter = starter;
      turn = starter;

      board = List.filled(24, 0);
      history.clear();

      whitePlaced = 0;
      blackPlaced = 0;
      phase = 0;

      selected = null;
      pendingRemoval = null;
      winner = null;
      winReason = '';
      gameOverSheetShown = false;
      firstMill = null;
      initialFirstRemover = null;

      initialRemovalPhase = false;
      firstInitialRemovalDone = false;

      showHint = false;
      hintDestination = null;
      replayMode = false;
      replayIndex = 0;
      seconds = 0;
      paused = false;

      millCelebration = false;
      highlightedMill.clear();

      status = (isBluetoothMode || isOnlineMode)
          ? 'مباراة جديدة • دور ${playerName(turn)}'
          : 'مباراة جديدة. يبدأ ${playerName(turn)}.';
    });

    if (!fromRemote) {
      _sendBluetoothAction({'t': 'restart'});
      _sendOnlineAction({'t': 'restart'});
    }

    _scheduleComputer();
  }

  void _hint() {
    if (!widget.computerMode) return;
    if (winner != null || turn != 1 || paused) return;
    if (pendingRemoval != null) return;
    int? best;
    int? fromBest;

    if (phase == 0) {
      for (int i = 0; i < 24; i++) {
        if (board[i] != 0) continue;

        board[i] = 1;
        final makes = hasMill(i, 1);
        board[i] = 0;

        if (makes) {
          best = i;
          break;
        }
      }

      if (best == null) {
        for (int i = 0; i < 24; i++) {
          if (board[i] == 0) {
            best = i;
            break;
          }
        }
      }
    } else if (phase == 1) {
      for (int i = 0; i < 24; i++) {
        if (board[i] != 1) continue;

        for (final n in near[i]) {
          if (board[n] != 0) continue;

          board[i] = 0;
          board[n] = 1;
          final makes = hasMill(n, 1);
          board[i] = 1;
          board[n] = 0;

          if (makes) {
            best = n;
            fromBest = i;
            break;
          }
        }

        if (best != null) break;
      }

      if (best == null) {
        for (int i = 0; i < 24; i++) {
          if (board[i] != 1) continue;

          final destinations = legalDestinations(i);

          if (destinations.isNotEmpty) {
            best = destinations.first;
            fromBest = i;
            break;
          }
        }
      }
    }

    setState(() {
      selected = fromBest;
      hintDestination = best;
      showHint = best != null;

      if (best != null) {
        status = phase == 0
            ? 'التلميح: النقطة المضيئة اقتراح لمكان الحجر.'
            : 'التلميح: اسحب الحجر إلى النقطة المضيئة.';
      } else {
        status = 'لا توجد حركة مقترحة.';
      }
    });
  }

  void _pause() {
    if (winner != null || replayMode || isBluetoothMode || isOnlineMode) return;
    setState(() {
      paused = !paused;
      status = paused ? 'اللعبة متوقفة مؤقتًا' : 'تم استئناف اللعب';
    });

    aiTimer?.cancel();

    if (!paused) {
      _scheduleComputer();
    }
  }

  void _replay() {
    if (history.isEmpty) return;
    aiTimer?.cancel();
    setState(() {
      replayMode = true;
      replayIndex = 0;
      board = List<int>.from(history.first);
      status = 'إعادة عرض المباراة';
    });
  }

  void _replayStep(int step) {
    if (history.isEmpty) return;
    final next = (replayIndex + step).clamp(0, history.length - 1);
    setState(() {
      replayIndex = next;
      board = List<int>.from(history[next]);
      status = 'الحركة ${replayIndex + 1} من ${history.length}';
    });
  }

  String _formatTime() {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    clock?.cancel();
    aiTimer?.cancel();
    millTimer?.cancel();
    _btSub?.cancel();
    _onlinePollTimer?.cancel();
    if (isBluetoothMode) {
      unawaited(BtBridge.disconnect());
    }
    if (isOnlineMode && widget.onlineRoomCode != null) {
      unawaited(OnlineRoomService.leaveRoom(widget.onlineRoomCode!));
    }
    _flyController.dispose();
    super.dispose();
  }

  Widget _bluetoothStatusBanner(bool isDarkBg) {
    final myTurn = isMyTurnInBluetooth;
    final connLabel = _btConnected ? 'متصل مباشرة' : 'منقطع';
    final turnLabel = !_btConnected
        ? 'انقطع الاتصال بالبلوتوث'
        : (myTurn ? 'دورك الآن' : 'بانتظار حركة صديقك');

    return Container(
      margin: const EdgeInsets.fromLTRB(18, 2, 18, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: !_btConnected
            ? Colors.redAccent.withOpacity(.16)
            : (myTurn
                ? widget.theme.accent.withOpacity(.22)
                : (isDarkBg
                    ? Colors.white.withOpacity(.07)
                    : Colors.black.withOpacity(.05))),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: !_btConnected
              ? Colors.redAccent.withOpacity(.6)
              : (myTurn
                  ? widget.theme.accent
                  : (isDarkBg ? Colors.white24 : Colors.black12)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                !_btConnected
                    ? Icons.bluetooth_disabled
                    : (myTurn
                        ? Icons.play_circle_fill
                        : Icons.hourglass_bottom),
                size: 16,
                color: !_btConnected
                    ? Colors.redAccent
                    : (isDarkBg ? Colors.white : Colors.black87),
              ),
              const SizedBox(width: 6),
              Text(
                turnLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: !_btConnected
                      ? Colors.redAccent
                      : (isDarkBg ? Colors.white : Colors.black87),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Text(
                connLabel,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: !_btConnected
                      ? Colors.redAccent
                      : (isDarkBg ? Colors.white70 : Colors.black54),
                ),
              ),
              if (!_btConnected) ...[
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => Navigator.pop(context),
                  child: const Text(
                    'خروج',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.redAccent,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _onlineStatusBanner(bool isDarkBg) {
    final myTurn = isMyTurnInOnline;
    final connLabel = _onlineConnected
        ? 'غرفة ${widget.onlineRoomCode ?? ''}'
        : 'غير متصل';
    final turnLabel = !_onlineConnected
        ? 'انقطع الاتصال بالغرفة'
        : (myTurn ? 'دورك الآن (أونلاين)' : 'بانتظار حركة صديقك');

    return Container(
      margin: const EdgeInsets.fromLTRB(18, 2, 18, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: !_onlineConnected
            ? Colors.redAccent.withOpacity(.16)
            : (myTurn
                ? widget.theme.accent.withOpacity(.22)
                : (isDarkBg
                    ? Colors.white.withOpacity(.07)
                    : Colors.black.withOpacity(.05))),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: !_onlineConnected
              ? Colors.redAccent.withOpacity(.6)
              : (myTurn
                  ? widget.theme.accent
                  : (isDarkBg ? Colors.white24 : Colors.black12)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                !_onlineConnected
                    ? Icons.cloud_off
                    : (myTurn
                        ? Icons.public
                        : Icons.hourglass_bottom),
                size: 16,
                color: !_onlineConnected
                    ? Colors.redAccent
                    : (isDarkBg ? Colors.white : Colors.black87),
              ),
              const SizedBox(width: 6),
              Text(
                turnLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: !_onlineConnected
                      ? Colors.redAccent
                      : (isDarkBg ? Colors.white : Colors.black87),
                ),
              ),
            ],
          ),
          Text(
            connLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: !_onlineConnected
                  ? Colors.redAccent
                  : (isDarkBg ? Colors.white70 : Colors.black54),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDarkBg =
        ThemeData.estimateBrightnessForColor(widget.appBackground) ==
            Brightness.dark;

    return Scaffold(
      backgroundColor: widget.appBackground,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: isDarkBg ? Colors.white : Colors.black87,
        centerTitle: true,
        title: Text(
          isOnlineMode
              ? 'أونلاين • ${widget.onlinePeerName ?? 'صديقك'} (${playerName(localBtPlayer)})'
              : isBluetoothMode
                  ? 'بلوتوث • ${widget.btPeerName ?? 'صديقك'} (${playerName(localBtPlayer)})'
                  : widget.computerMode
                      ? 'الكمبيوتر'
                      : 'ثبّت • BAHMAD THABET',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        actions: [
          if (!isBluetoothMode && !isOnlineMode)
            IconButton(
              tooltip: 'إيقاف مؤقت',
              icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              onPressed: _pause,
            ),
          IconButton(
            tooltip: 'مباراة جديدة',
            icon: const Icon(Icons.refresh),
            onPressed: () => _restart(),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDarkBg
                ? [
                    widget.appBackground,
                    const Color(0xff171819),
                  ]
                : [
                    widget.appBackground,
                    widget.appBackground,
                  ],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth = math.max(0.0, constraints.maxWidth - 28);
              final availableHeight = math.max(0.0, constraints.maxHeight);

              final boardSize = math.min(
                availableWidth,
                availableHeight * .53,
              ).clamp(0.0, 540.0);
              _currentBoardSize = boardSize;

              return Column(
                children: [
                  if (isBluetoothMode) _bluetoothStatusBanner(isDarkBg),
                  if (isOnlineMode) _onlineStatusBanner(isDarkBg),
                  SizedBox(
                    height: 54,
                    child: _stoneQueueRow(
                      player: 2,
                      placed: blackPlaced,
                      active: turn == 2,
                      isTop: true,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 4,
                    ),
                    child: Container(
                      width: double.infinity,
                      height: 46,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isDarkBg
                            ? Colors.white.withOpacity(.05)
                            : Colors.black.withOpacity(.04),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDarkBg
                              ? Colors.white.withOpacity(.08)
                              : Colors.black.withOpacity(.06),
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(
                            _formatTime(),
                            style: TextStyle(
                              color: isDarkBg
                                  ? Colors.white60
                                  : Colors.black54,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              child: Text(
                                status,
                                key: ValueKey(status),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                  color: isDarkBg
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$computerCount : $playerCount',
                            style: TextStyle(
                              color: isDarkBg
                                  ? Colors.white70
                                  : Colors.black87,
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: SizedBox(
                        width: boardSize,
                        height: boardSize,
                        child: _boardWidget(boardSize),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 54,
                    child: _stoneQueueRow(
                      player: 1,
                      placed: whitePlaced,
                      active: turn == 1,
                      isTop: false,
                    ),
                  ),
                  if (replayMode)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          onPressed: () => _replayStep(-1),
                          icon: Icon(
                            Icons.skip_previous,
                            color: isDarkBg ? Colors.white : Colors.black87,
                          ),
                        ),
                        Text(
                          '${replayIndex + 1} / ${history.length}',
                          style: TextStyle(
                            color: isDarkBg ? Colors.white : Colors.black87,
                          ),
                        ),
                        IconButton(
                          onPressed: () => _replayStep(1),
                          icon: Icon(
                            Icons.skip_next,
                            color: isDarkBg ? Colors.white : Colors.black87,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              replayMode = false;
                              status = 'تم إغلاق إعادة العرض';
                            });
                          },
                          child: const Text('إغلاق'),
                        ),
                      ],
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        if (widget.computerMode && !replayMode)
                          _actionButton(
                            'تلميح',
                            Icons.lightbulb_outline,
                            _hint,
                          ),
                        _actionButton('إعادة العرض', Icons.replay, _replay),
                        _actionButton(
                          'مباراة جديدة',
                          Icons.refresh,
                          () => _restart(),
                        ),
                        _actionButton(
                          'الرئيسية',
                          Icons.home,
                          () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _stoneQueueRow({
    required int player,
    required int placed,
    required bool active,
    required bool isTop,
  }) {
    final remaining = (12 - placed).clamp(0, 12);
    final showReadyCenterBall = active && phase == 0 && remaining > 0;
    final queueCount = showReadyCenterBall ? remaining - 1 : remaining;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 20,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                queueCount,
                (index) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2.5),
                  child: _playerBall(player, 18),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 26,
            child: Center(
              child: showReadyCenterBall
                  ? _playerBall(player, 24, floating: true)
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _boardWidget(double size) {
    final t = widget.theme;
    final stoneSize = size * .082;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            final index = _nearestPoint(details.localPosition, size);
            if (index != null) {
              _tapNode(index);
            }
          },
          child: CustomPaint(
            size: Size(size, size),
            painter: BoardPainter(
              points: points,
              edges: edges,
              theme: t,
              highlightedMill: highlightedMill,
              millCelebration: millCelebration,
            ),
          ),
        ),
        for (int i = 0; i < 24; i++) _stoneWidget(i, size),
        if (_flyingStone != null)
          AnimatedBuilder(
            animation: _flyController,
            builder: (context, child) {
              final curved = CurvedAnimation(
                parent: _flyController,
                curve: Curves.easeOutCubic,
              ).value;
              final pos = Offset.lerp(
                _flyingStone!.startOffset,
                _flyingStone!.endOffset,
                curved,
              )!;
              final floatLift = math.sin(curved * math.pi) * 6.0;
              return Positioned(
                left: pos.dx - (stoneSize * 1.14) / 2,
                top: pos.dy - (stoneSize * 1.14) / 2 - floatLift,
                child: IgnorePointer(
                  child: _playerBall(
                    _flyingStone!.player,
                    stoneSize * 1.14,
                    floating: true,
                  ),
                ),
              );
            },
          ),
        if (millCelebration)
          Positioned(
            top: 10,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: AnimatedOpacity(
                  opacity: millCelebration ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xff232425).withOpacity(.92),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: Colors.white.withOpacity(.65),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.white.withOpacity(.25),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: const Text(
                      'ثبّت!',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _stoneWidget(int i, double size) {
    final t = widget.theme;
    final value = board[i];
    final isSelected = selected == i && value == turn;
    final isHint = showHint && hintDestination == i;
    final isMill = highlightedMill.contains(i);

    final isLegal = widget.showLegalMoves &&
        selected != null &&
        legalDestinations(selected!).contains(i) &&
        phase == 1 &&
        pendingRemoval == null &&
        (!isBluetoothMode || isMyTurnInBluetooth) &&
        (!isOnlineMode || isMyTurnInOnline);

    final canRemovable = pendingRemoval != null &&
        value == 3 - pendingRemoval! &&
        (!isBluetoothMode || isMyTurnInBluetooth) &&
        (!isOnlineMode || isMyTurnInOnline);

    final canDrag = !paused &&
        !replayMode &&
        winner == null &&
        pendingRemoval == null &&
        phase == 1 &&
        value == turn &&
        !(widget.computerMode && turn == 2) &&
        (!isBluetoothMode || isMyTurnInBluetooth) &&
        (!isOnlineMode || isMyTurnInOnline);

    final stoneSize = size * .082;

    final stone = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: stoneSize,
      height: stoneSize,
      transform: Matrix4.identity()
        ..scale(isSelected ? 1.12 : (isMill ? 1.06 : 1.0)),
      transformAlignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: value == 1
            ? const RadialGradient(
                center: Alignment(-.3, -.35),
                radius: .9,
                colors: [
                  Color(0xffffffff),
                  Color(0xfff5f5f5),
                  Color(0xffdedede),
                  Color(0xffbdbdbd),
                ],
                stops: [0, .35, .75, 1],
              )
            : value == 2
                ? const RadialGradient(
                    center: Alignment(-.3, -.35),
                    radius: .9,
                    colors: [
                      Color(0xff5c5d5f),
                      Color(0xff2c2d2f),
                      Color(0xff161718),
                      Color(0xff0b0b0c),
                    ],
                    stops: [0, .25, .65, 1],
                  )
                : null,
        color: value == 0
            ? (isLegal || isHint
                ? Colors.white.withOpacity(.85)
                : Colors.transparent)
            : null,
        border: Border.all(
          color: isMill
              ? Colors.white
              : isSelected
                  ? Colors.white
                  : isHint
                      ? Colors.white
                      : isLegal
                          ? Colors.white
                          : canRemovable
                              ? Colors.redAccent.withOpacity(.85)
                              : value == 1
                                  ? const Color(0xffe0e0e0)
                                  : value == 2
                                      ? const Color(0xff3c3d3f)
                                      : Colors.transparent,
          width: isMill || isSelected || isHint || isLegal
              ? 2.4
              : canRemovable
                  ? 2.0
                  : 1.0,
        ),
        boxShadow: value == 0 && !(isLegal || isHint)
            ? []
            : [
                BoxShadow(
                  color: isMill || isSelected || isHint || isLegal
                      ? Colors.white.withOpacity(.55)
                      : Colors.black.withOpacity(.45),
                  blurRadius: isMill || isSelected || isHint || isLegal
                      ? 12
                      : 6,
                  spreadRadius: isMill || isSelected || isHint || isLegal
                      ? 2
                      : 0.5,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: value == 0
          ? (isLegal || isHint
              ? Center(
                  child: Container(
                    width: stoneSize * .28,
                    height: stoneSize * .28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.lines.withOpacity(.75),
                    ),
                  ),
                )
              : null)
          : Align(
              alignment: const Alignment(-.3, -.35),
              child: Container(
                width: stoneSize * .22,
                height: stoneSize * .15,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(value == 1 ? .85 : .25),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
    );

    final floatingStone = _playerBall(
      value,
      stoneSize * 1.18,
      floating: true,
    );

    return Positioned(
      left: points[i].dx * size - stoneSize / 2,
      top: points[i].dy * size - stoneSize / 2,
      child: DragTarget<int>(
        onWillAcceptWithDetails: (details) {
          final from = details.data;

          return !paused &&
              !replayMode &&
              winner == null &&
              pendingRemoval == null &&
              phase == 1 &&
              from != i &&
              from >= 0 &&
              from < 24 &&
              board[from] == turn &&
              board[i] == 0 &&
              near[from].contains(i) &&
              !(widget.computerMode && turn == 2) &&
              (!isBluetoothMode || isMyTurnInBluetooth) &&
              (!isOnlineMode || isMyTurnInOnline);
        },
        onAcceptWithDetails: (details) {
          _dragMove(details.data, i);
        },
        builder: (context, candidates, rejected) {
          final isHoverTarget = candidates.isNotEmpty;
          final displayStone = isHoverTarget
              ? Container(
                  width: stoneSize * 1.12,
                  height: stoneSize * 1.12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(.45),
                    border: Border.all(color: Colors.white, width: 2.2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.white.withOpacity(.65),
                        blurRadius: 12,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                )
              : stone;

          return Draggable<int>(
            data: i,
            maxSimultaneousDrags: canDrag ? 1 : 0,
            feedback: Material(
              color: Colors.transparent,
              child: Transform.translate(
                offset: const Offset(0, -8),
                child: floatingStone,
              ),
            ),
            childWhenDragging: Opacity(
              opacity: .22,
              child: stone,
            ),
            child: GestureDetector(
              onTap: () {
                if (pendingRemoval != null || phase == 0 || phase == 1) {
                  _tapNode(i);
                }
              },
              child: displayStone,
            ),
          );
        },
      ),
    );
  }

  int? _nearestPoint(Offset pos, double size) {
    int best = 0;
    double distance = double.infinity;
    for (int i = 0; i < 24; i++) {
      final target = Offset(points[i].dx * size, points[i].dy * size);
      final d = (target - pos).distance;

      if (d < distance) {
        distance = d;
        best = i;
      }
    }

    return distance < size * .095 ? best : null;
  }

  Widget _playerBall(int player, double size, {bool floating = false}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: player == 1
            ? const RadialGradient(
                center: Alignment(-.3, -.35),
                colors: [
                  Colors.white,
                  Color(0xffececec),
                  Color(0xffbdbdbd),
                ],
              )
            : const RadialGradient(
                center: Alignment(-.3, -.35),
                colors: [
                  Color(0xff5c5d5f),
                  Color(0xff262729),
                  Color(0xff0b0b0c),
                ],
              ),
        border: Border.all(
          color: player == 1
              ? const Color(0xffe0e0e0)
              : const Color(0xff3c3d3f),
          width: floating ? 1.2 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(floating ? .6 : .45),
            blurRadius: size * (floating ? .42 : .22),
            spreadRadius: floating ? 1.5 : 0,
            offset: Offset(0, size * (floating ? .26 : .12)),
          ),
        ],
      ),
    );
  }

  Widget _actionButton(String title, IconData icon, VoidCallback action) {
    final isDarkBg =
        ThemeData.estimateBrightnessForColor(widget.appBackground) ==
            Brightness.dark;
    return OutlinedButton.icon(
      onPressed: action,
      icon: Icon(icon, size: 17),
      label: Text(title, style: const TextStyle(fontSize: 12)),
      style: OutlinedButton.styleFrom(
        foregroundColor: isDarkBg ? Colors.white : Colors.black87,
        backgroundColor: isDarkBg
            ? Colors.white.withOpacity(.04)
            : Colors.black.withOpacity(.03),
        side: BorderSide(
          color: isDarkBg
              ? Colors.white.withOpacity(.22)
              : Colors.black.withOpacity(.2),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        minimumSize: const Size(0, 34),
      ),
    );
  }
}

class BoardPainter extends CustomPainter {
  final List<Offset> points;
  final List<List<int>> edges;
  final BoardTheme theme;
  final List<int> highlightedMill;
  final bool millCelebration;

  BoardPainter({
    required this.points,
    required this.edges,
    required this.theme,
    required this.highlightedMill,
    required this.millCelebration,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(2),
        const Radius.circular(20),
      ),
      Paint()
        ..color = Colors.black.withOpacity(.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );

    final boardRect = rect.deflate(4);

    final woodPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          theme.wood.withOpacity(.96),
          theme.wood,
          Color.lerp(theme.wood, Colors.black, 0.08)!,
        ],
      ).createShader(boardRect);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        boardRect,
        const Radius.circular(18),
      ),
      woodPaint,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        boardRect,
        const Radius.circular(18),
      ),
      Paint()
        ..color = Colors.white.withOpacity(.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * .006,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        boardRect.deflate(size.width * .006),
        const Radius.circular(17),
      ),
      Paint()
        ..color = theme.lines.withOpacity(.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * .005,
    );

    final boardLines = Paint()
      ..color = theme.lines
      ..strokeWidth = size.width * .011
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (final edge in edges) {
      final a = Offset(
        points[edge[0]].dx * size.width,
        points[edge[0]].dy * size.height,
      );

      final b = Offset(
        points[edge[1]].dx * size.width,
        points[edge[1]].dy * size.height,
      );

      canvas.drawLine(a, b, boardLines);
    }

    for (final point in points) {
      final center = Offset(
        point.dx * size.width,
        point.dy * size.height,
      );

      final radius = size.width * (12 / 600);

      canvas.drawCircle(
        center,
        radius,
        Paint()..color = theme.points,
      );

      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = theme.lines
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * .005,
      );
    }

    if (millCelebration && highlightedMill.length == 3) {
      final a = Offset(
        points[highlightedMill.first].dx * size.width,
        points[highlightedMill.first].dy * size.height,
      );

      final b = Offset(
        points[highlightedMill.last].dx * size.width,
        points[highlightedMill.last].dy * size.height,
      );

      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = Colors.white.withOpacity(.55)
          ..strokeWidth = size.width * .036
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );

      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = Colors.white.withOpacity(.9)
          ..strokeWidth = size.width * .008
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant BoardPainter oldDelegate) {
    return oldDelegate.theme != theme ||
        oldDelegate.millCelebration != millCelebration ||
        !listEquals(oldDelegate.highlightedMill, highlightedMill);
  }
}
