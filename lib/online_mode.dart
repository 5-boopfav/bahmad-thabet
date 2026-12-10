import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';

class OnlineRoomService {
  static const String _configuredUrl = String.fromEnvironment(
    'THABET_RTDB_URL',
    defaultValue: 'https://bahmad-thabet-default-rtdb.firebaseio.com',
  );

  static String get baseUrl {
    final clean = _configuredUrl.trim();
    return clean.endsWith('/') ? clean.substring(0, clean.length - 1) : clean;
  }

  static bool get isConfigured =>
      baseUrl.startsWith('https://') && !baseUrl.contains('YOUR-PROJECT-ID');

  static String generateRoomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = math.Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  static Uri _roomUri(String code) =>
      Uri.parse('$baseUrl/thabet_rooms/${code.trim().toUpperCase()}.json');

  static Future<Map<String, dynamic>?> fetchRoom(String code) async {
    if (!isConfigured) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(_roomUri(code));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode < 200 ||
          resp.statusCode >= 300 ||
          body.isEmpty ||
          body == 'null') {
        return null;
      }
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

  static Future<bool> _writeRoom(
    String code,
    Map<String, dynamic> data, {
    bool replaceAll = false,
  }) async {
    if (!isConfigured) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = replaceAll
          ? await client.putUrl(_roomUri(code))
          : await client.patchUrl(_roomUri(code));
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
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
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
    };
    return _writeRoom(code, payload, replaceAll: true);
  }

  static Future<Map<String, dynamic>?> joinRoom({
    required String code,
    required String guestName,
  }) async {
    final room = await fetchRoom(code);
    if (room == null) return null;
    final hostPlayer = (room['hostPlayer'] == 2) ? 2 : 1;
    final ok = await _writeRoom(code, {
      'guestJoined': true,
      'guestName': guestName,
      'status': 'playing',
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
    if (!ok) return null;
    return <String, dynamic>{
      'guestPlayer': 3 - hostPlayer,
      'hostName': (room['hostName'] ?? 'اللاعب الأول').toString(),
    };
  }

  static Future<bool> publishEvent({
    required String code,
    required int nextSeq,
    required Map<String, dynamic> eventPayload,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _writeRoom(code, {
      'seq': nextSeq,
      'updatedAt': now,
      'lastEvent': <String, dynamic>{
        'seq': nextSeq,
        'at': now,
        'data': eventPayload,
      },
    });
  }

  static Future<void> leaveRoom(String code) => _writeRoom(code, {
        'status': 'left',
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
}

class OnlineLobbySheet extends StatefulWidget {
  final dynamic theme;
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
  final _nameCtrl = TextEditingController(text: 'لاعب');
  final _codeCtrl = TextEditingController();
  bool _creating = false;
  bool _joining = false;
  bool _waiting = false;
  String? _createdCode;
  int _hostPlayer = 1;
  Timer? _pollTimer;
  String _status =
      'أنشئ غرفة جديدة وأرسل الرمز لصديقك، أو أدخل رمز الغرفة للانضمام.';

  Color get _accent =>
      (widget.theme?.accent as Color?) ?? const Color(0xffe5a95c);

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (_waiting && _createdCode != null) {
      unawaited(OnlineRoomService.leaveRoom(_createdCode!));
    }
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  String _nameOr(String fallback) {
    final t = _nameCtrl.text.trim();
    return t.isEmpty ? fallback : t;
  }

  Future<void> _createRoom(int side) async {
    if (_creating || _joining || !mounted) return;
    if (!OnlineRoomService.isConfigured) {
      setState(() {
        _status =
            'يرجى ضبط رابط قاعدة بيانات Firebase عبر THABET_RTDB_URL لتفعيل الأونلاين.';
      });
      return;
    }

    final code = OnlineRoomService.generateRoomCode();
    setState(() {
      _creating = true;
      _hostPlayer = side;
      _createdCode = code;
      _status = 'جارٍ إنشاء الغرفة $code...';
    });

    final ok = await OnlineRoomService.createRoom(
      code: code,
      hostPlayer: side,
      hostName: _nameOr('اللاعب المضيف'),
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _creating = false;
        _createdCode = null;
        _status = 'تعذر إنشاء الغرفة. تحقق من الاتصال وإعدادات قاعدة البيانات.';
      });
      return;
    }

    setState(() {
      _creating = false;
      _waiting = true;
      _status = 'تم إنشاء الغرفة ($code). أرسل الرمز لصديقك؛ جارٍ الانتظار...';
    });

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || !_waiting || _createdCode == null) return;
      final room = await OnlineRoomService.fetchRoom(_createdCode!);
      if (!mounted || room == null || room['guestJoined'] != true) return;
      _pollTimer?.cancel();
      _waiting = false;
      final peer = (room['guestName'] ?? 'صديقك').toString().trim();
      final seq = (room['seq'] is int) ? room['seq'] as int : 0;
      widget.onConnected(
        _createdCode!,
        _hostPlayer,
        peer.isEmpty ? 'صديقك' : peer,
        seq,
      );
    });
  }

  Future<void> _cancelRoom() async {
    _pollTimer?.cancel();
    final code = _createdCode;
    setState(() {
      _waiting = false;
      _createdCode = null;
      _status = 'تم إلغاء الغرفة.';
    });
    if (code != null) await OnlineRoomService.leaveRoom(code);
  }

  Future<void> _joinRoom() async {
    if (_creating || _joining || !mounted) return;
    if (!OnlineRoomService.isConfigured) {
      setState(() {
        _status =
            'يرجى ضبط رابط قاعدة بيانات Firebase عبر THABET_RTDB_URL لتفعيل الأونلاين.';
      });
      return;
    }

    final code = _codeCtrl.text.trim().toUpperCase();
    if (code.length < 4) {
      setState(() => _status = 'أدخل رمز الغرفة الصحيح أولاً.');
      return;
    }

    setState(() {
      _joining = true;
      _status = 'جارٍ الانضمام إلى الغرفة $code...';
    });

    final info = await OnlineRoomService.joinRoom(
      code: code,
      guestName: _nameOr('اللاعب الضيف'),
    );
    if (!mounted) return;
    if (info == null) {
      setState(() {
        _joining = false;
        _status = 'لم يتم العثور على الغرفة أو تعذر الاتصال بها.';
      });
      return;
    }

    setState(() => _joining = false);
    widget.onConnected(
      code,
      (info['guestPlayer'] as int?) ?? 2,
      (info['hostName'] as String?) ?? 'صديقك',
      0,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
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
                  color: _accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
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
              if (_waiting && _createdCode != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _accent.withOpacity(.5)),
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
                          color: _accent,
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      CircularProgressIndicator(color: _accent),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _cancelRoom,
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
                                backgroundColor: _accent,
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
                        controller: _codeCtrl,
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
                        backgroundColor: _accent,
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
