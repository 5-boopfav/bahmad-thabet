import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const String kThabetSingaporeDbUrl =
    'https://bahmad-thabet-default-rtdb.asia-southeast1.firebasedatabase.app';

class OnlinePresenceEntry {
  final String id;
  final String name;
  final bool isOnline;
  final int lastSeenMs;

  const OnlinePresenceEntry({
    required this.id,
    required this.name,
    required this.isOnline,
    required this.lastSeenMs,
  });

  factory OnlinePresenceEntry.fromJson(String id, Map<String, dynamic> data) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final rawSeen = (data['lastSeen'] as num?)?.toInt() ?? 0;
    final rawOnline = data['online'] == true;
    final activeRecently = (nowMs - rawSeen) <= 45000;
    return OnlinePresenceEntry(
      id: id,
      name: (data['name'] as String?)?.trim().isNotEmpty == true
          ? (data['name'] as String).trim()
          : 'لاعب',
      isOnline: rawOnline && activeRecently,
      lastSeenMs: rawSeen,
    );
  }
}

class OnlineInviteEntry {
  final String inviteId;
  final String fromId;
  final String fromName;
  final String roomCode;
  final String status;

  const OnlineInviteEntry({
    required this.inviteId,
    required this.fromId,
    required this.fromName,
    required this.roomCode,
    required this.status,
  });
}

class ThabetOnlineClient {
  ThabetOnlineClient({String baseUrl = kThabetSingaporeDbUrl})
      : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl;

  final String baseUrl;

  Uri _nodeUri(String path) {
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse('$baseUrl/$cleanPath.json');
  }

  Future<bool> upsertPresence({
    required String playerId,
    required String playerName,
    required bool isOnline,
  }) async {
    try {
      final payload = jsonEncode({
        'name': playerName.trim().isEmpty ? 'لاعب' : playerName.trim(),
        'online': isOnline,
        'lastSeen': DateTime.now().millisecondsSinceEpoch,
      });
      final res = await http.patch(_nodeUri('presence/$playerId'), body: payload);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<List<OnlinePresenceEntry>> fetchAllPresence() async {
    try {
      final res = await http.get(_nodeUri('presence'));
      if (res.statusCode < 200 || res.statusCode >= 300) return [];
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return [];
      final list = <OnlinePresenceEntry>[];
      decoded.forEach((key, value) {
        if (value is Map) {
          list.add(
            OnlinePresenceEntry.fromJson(
              key.toString(),
              Map<String, dynamic>.from(value),
            ),
          );
        }
      });
      list.sort((a, b) {
        if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<Set<String>> fetchAddedIds(String myPlayerId) async {
    try {
      final res = await http.get(_nodeUri('friends/$myPlayerId'));
      if (res.statusCode < 200 || res.statusCode >= 300) return {};
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return {};
      return decoded.keys.map((e) => e.toString()).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<bool> addPlayer({
    required String myPlayerId,
    required OnlinePresenceEntry target,
  }) async {
    try {
      final payload = jsonEncode({
        'name': target.name,
        'addedAt': DateTime.now().millisecondsSinceEpoch,
      });
      final res = await http.put(
        _nodeUri('friends/$myPlayerId/${target.id}'),
        body: payload,
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<String?> createRoomWithHost({
    required String hostId,
    required String hostName,
    required String hostSide,
  }) async {
    final code = (100000 + Random().nextInt(900000)).toString();
    try {
      final payload = jsonEncode({
        'code': code,
        'hostId': hostId,
        'hostName': hostName,
        'hostSide': hostSide,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'status': 'waiting',
      });
      final res = await http.put(_nodeUri('rooms/$code'), body: payload);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return code;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> sendPlayInvite({
    required String fromId,
    required String fromName,
    required String toId,
    required String roomCode,
  }) async {
    final inviteId = '${fromId}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final payload = jsonEncode({
        'fromId': fromId,
        'fromName': fromName,
        'roomCode': roomCode,
        'status': 'pending',
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      });
      final res = await http.put(
        _nodeUri('invites/$toId/$inviteId'),
        body: payload,
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<List<OnlineInviteEntry>> fetchPendingInvites(String myPlayerId) async {
    try {
      final res = await http.get(_nodeUri('invites/$myPlayerId'));
      if (res.statusCode < 200 || res.statusCode >= 300) return [];
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return [];
      final invites = <OnlineInviteEntry>[];
      decoded.forEach((key, value) {
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          if ((map['status']?.toString() ?? 'pending') == 'pending') {
            invites.add(
              OnlineInviteEntry(
                inviteId: key.toString(),
                fromId: map['fromId']?.toString() ?? '',
                fromName: map['fromName']?.toString() ?? 'لاعب',
                roomCode: map['roomCode']?.toString() ?? '',
                status: map['status']?.toString() ?? 'pending',
              ),
            );
          }
        }
      });
      return invites;
    } catch (_) {
      return [];
    }
  }

  Future<void> markInviteHandled(String myPlayerId, String inviteId) async {
    try {
      await http.patch(
        _nodeUri('invites/$myPlayerId/$inviteId'),
        body: jsonEncode({'status': 'handled'}),
      );
    } catch (_) {}
  }
}

class BahmadOnlineLobbySheet extends StatefulWidget {
  const BahmadOnlineLobbySheet({
    super.key,
    required this.onStartMatch,
    this.initialName = 'لاعب',
  });

  final String initialName;
  final void Function({
    required String roomCode,
    required String mySide,
    required String opponentName,
  }) onStartMatch;

  @override
  State<BahmadOnlineLobbySheet> createState() => _BahmadOnlineLobbySheetState();
}

class _BahmadOnlineLobbySheetState extends State<BahmadOnlineLobbySheet> {
  final ThabetOnlineClient _client = ThabetOnlineClient();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  late final String _myPlayerId;

  Timer? _heartbeatTimer;
  Timer? _pollTimer;
  bool _loading = true;
  String? _statusMessage;
  String _searchQuery = '';
  List<OnlinePresenceEntry> _players = [];
  Set<String> _addedIds = {};
  List<OnlineInviteEntry> _invites = [];

  @override
  void initState() {
    super.initState();
    _myPlayerId = 'p_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999)}';
    _nameController.text = widget.initialName.trim().isEmpty ? 'لاعب' : widget.initialName.trim();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
    _bootstrapPresenceAndPolling();
  }

  Future<void> _bootstrapPresenceAndPolling() async {
    await _client.upsertPresence(
      playerId: _myPlayerId,
      playerName: _nameController.text,
      isOnline: true,
    );
    await _refreshLobbyState();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _client.upsertPresence(
        playerId: _myPlayerId,
        playerName: _nameController.text,
        isOnline: true,
      );
    });
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      _refreshLobbyState();
    });
  }

  Future<void> _refreshLobbyState() async {
    final all = await _client.fetchAllPresence();
    final added = await _client.fetchAddedIds(_myPlayerId);
    final invites = await _client.fetchPendingInvites(_myPlayerId);
    if (!mounted) return;
    setState(() {
      _players = all.where((p) => p.id != _myPlayerId).toList();
      _addedIds = added;
      _invites = invites;
      _loading = false;
    });
  }

  Future<void> _onAddPlayer(OnlinePresenceEntry entry) async {
    final ok = await _client.addPlayer(myPlayerId: _myPlayerId, target: entry);
    if (!mounted) return;
    setState(() {
      if (ok) {
        _addedIds.add(entry.id);
        _statusMessage = 'تمت إضافة ${entry.name} إلى قائمتك.';
      } else {
        _statusMessage = 'تعذر إضافة ${entry.name}. تحقق من الاتصال بقاعدة سنغافورة.';
      }
    });
  }

  Future<void> _onInviteAndPlay(OnlinePresenceEntry entry) async {
    await _client.addPlayer(myPlayerId: _myPlayerId, target: entry);
    final roomCode = await _client.createRoomWithHost(
      hostId: _myPlayerId,
      hostName: _nameController.text,
      hostSide: 'white',
    );
    if (roomCode == null) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر إنشاء الغرفة. تحقق من الاتصال وإعدادات قاعدة البيانات.';
      });
      return;
    }
    final sent = await _client.sendPlayInvite(
      fromId: _myPlayerId,
      fromName: _nameController.text,
      toId: entry.id,
      roomCode: roomCode,
    );
    if (!mounted) return;
    if (!sent) {
      setState(() {
        _statusMessage = 'تم إنشاء الغرفة $roomCode ولكن تعذر إرسال الدعوة لـ ${entry.name}.';
      });
      return;
    }
    Navigator.of(context).pop();
    widget.onStartMatch(
      roomCode: roomCode,
      mySide: 'white',
      opponentName: entry.name,
    );
  }

  Future<void> _acceptInvite(OnlineInviteEntry invite) async {
    await _client.markInviteHandled(_myPlayerId, invite.inviteId);
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onStartMatch(
      roomCode: invite.roomCode,
      mySide: 'black',
      opponentName: invite.fromName,
    );
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    _pollTimer?.cancel();
    _client.upsertPresence(
      playerId: _myPlayerId,
      playerName: _nameController.text,
      isOnline: false,
    );
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _searchQuery.isEmpty
        ? _players
        : _players.where((p) => p.name.toLowerCase().contains(_searchQuery)).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'اللعب أونلاين — بحث ومتصلون',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'اسمك الظاهر للمتصلين',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (val) => _client.upsertPresence(
                  playerId: _myPlayerId,
                  playerName: val,
                  isOnline: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: 'ابحث عن اسم لاعب...',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
              ),
              if (_invites.isNotEmpty) ...[
                const SizedBox(height: 12),
                ..._invites.map(
                  (inv) => Card(
                    color: Colors.amber.shade50,
                    child: ListTile(
                      title: Text('دعوة لعب من ${inv.fromName}'),
                      subtitle: Text('غرفة رقم: ${inv.roomCode}'),
                      trailing: ElevatedButton(
                        onPressed: () => _acceptInvite(inv),
                        child: const Text('قبول واللعب'),
                      ),
                    ),
                  ),
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMessage!,
                  style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 12),
              if (_loading)
                const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
              else if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    'لا يوجد لاعبون مطابقون للبحث حالياً.',
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ...filtered.map((entry) {
                  final isAdded = _addedIds.contains(entry.id);
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(
                        Icons.circle,
                        size: 13,
                        color: entry.isOnline ? Colors.green : Colors.grey,
                      ),
                      title: Text(entry.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(entry.isOnline ? 'متصل الآن' : 'غير متصل'),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: isAdded ? null : () => _onAddPlayer(entry),
                            child: Text(isAdded ? 'تمت الإضافة' : 'إضافة'),
                          ),
                          ElevatedButton(
                            onPressed: () => _onInviteAndPlay(entry),
                            child: const Text('لعب'),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}
