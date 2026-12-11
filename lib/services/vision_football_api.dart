import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'credential_vault.dart';

/// Personal API credential, outside the portable IPTV preference backup.
class VisionFootballApi {
  static const enabledPref = 'vision_iptv_football_scores_enabled';
  static int? remaining, limit;
  static bool _busy = false;

  static Future<File> _keyFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/vision_football_key.enc');

  static Future<String> readKey() async {
    final file = await _keyFile();
    if (!await file.exists()) return '';
    return await CredentialVault.reveal(await file.readAsString()) ?? '';
  }

  static Future<void> saveKey(String value) async {
    final file = await _keyFile();
    final key = value.trim();
    if (key.isEmpty) {
      if (await file.exists()) await file.delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledPref, false);
    } else {
      if (!RegExp(r'^[A-Za-z0-9_-]{10,128}$').hasMatch(key)) {
        throw const FormatException('Formato de clave no válido');
      }
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(await CredentialVault.protect(key), flush: true);
      await temp.rename(file.path);
    }
    remaining = null;
    limit = null;
  }

  static int? _number(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  static String get quota => remaining == null || limit == null
      ? 'Sin comprobar'
      : '$remaining / $limit disponibles';

  static Future<Map<String,dynamic>> _get(String path, Map<String,String> query) async {
    final key = await readKey();
    if (key.isEmpty) throw const VisionFootballError('Introduce primero tu clave API.');
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.https('v3.football.api-sports.io', path, query))
        ..followRedirects = false
        ..headers['x-apisports-key'] = key;
      final streamed = await client.send(request).timeout(const Duration(seconds: 15));
      final response = await http.Response.fromStream(streamed).timeout(const Duration(seconds: 15));
      remaining = _number(response.headers['x-ratelimit-requests-remaining']) ?? remaining;
      limit = _number(response.headers['x-ratelimit-requests-limit']) ?? limit;
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const VisionFootballError('Clave no válida o acceso no autorizado.');
      }
      if (response.statusCode == 429) throw const VisionFootballError('Límite de consultas alcanzado. Inténtalo más tarde.');
      if (response.statusCode != 200) throw VisionFootballError('Respuesta HTTP ${response.statusCode}.');
      final data = jsonDecode(response.body);
      if (data is! Map<String,dynamic>) throw const VisionFootballError('Respuesta de API no reconocida.');
      final errors = data['errors'];
      if ((errors is Map && errors.isNotEmpty) || (errors is List && errors.isNotEmpty)) {
        final fields = errors is Map ? errors.keys.join(' ').toLowerCase() : '';
        if (fields.contains('requests') || fields.contains('rate')) {
          throw const VisionFootballError('Cuota o frecuencia de consultas agotada.');
        }
        if (fields.contains('token') || fields.contains('key')) throw const VisionFootballError('Clave no válida.');
        if (fields.contains('plan') || fields.contains('season')) throw const VisionFootballError('Datos no disponibles para tu plan.');
        throw const VisionFootballError('La API rechazó la consulta. Revisa tu cuenta.');
      }
      return data;
    } on VisionFootballError {
      rethrow;
    } catch (_) {
      // Never show raw HTTP exceptions, response bodies, or headers.
      throw const VisionFootballError('No se pudo contactar con API-Football. Revisa la conexión.');
    } finally {
      client.close();
    }
  }

  static Future<String> diagnose({bool live = false}) async {
    if (_busy) return 'Ya hay una comprobación en curso.';
    _busy = true;
    try {
      if (live) {
        if (remaining == 0) return 'Cuota diaria agotada. Comprueba el estado de la cuenta.';
        final data = await _get('/fixtures', {'live':'all'});
        final raw = data['response'];
        if (raw is! List) throw const VisionFootballError('Respuesta de partidos no reconocida.');
        final lines = <String>[];
        for (final item in raw.take(5).whereType<Map>()) {
          final teams = item['teams'], goals = item['goals'], fixture = item['fixture'];
          if (teams is! Map || goals is! Map || fixture is! Map) continue;
          final home = teams['home'], away = teams['away'], status = fixture['status'];
          if (home is! Map || away is! Map) continue;
          final minute = status is Map ? status['elapsed'] : null;
          lines.add('${home['name']} ${goals['home'] ?? '–'} - ${goals['away'] ?? '–'} ${away['name']}${minute == null ? '' : ' · $minute min'}');
        }
        return 'Partidos devueltos en directo: ${raw.length}\nCuota: $quota${lines.isEmpty ? '' : '\n\n${lines.join('\n')}'}';
      }
      final data = await _get('/status', {});
      final status = data['response'];
      if (status is! Map || status['requests'] is! Map) throw const VisionFootballError('Respuesta de estado no reconocida.');
      final requests = status['requests'] as Map;
      final subscription = status['subscription'];
      final current = _number(requests['current']);
      limit = _number(requests['limit_day']) ?? limit;
      final max = limit;
      if (current != null && max != null) remaining = (max-current).clamp(0,max).toInt();
      final plan = subscription is Map ? subscription['plan'] : null;
      final active = subscription is Map ? subscription['active'] : null;
      return 'Conexión correcta\nPlan: ${plan ?? 'No indicado'}${active == false ? ' (inactivo)' : ''}\nCuota diaria: $quota';
    } on VisionFootballError catch(e) {
      return e.message;
    } catch (_) {
      return 'No se pudo completar la comprobación.';
    } finally {
      _busy = false;
    }
  }
}

class VisionFootballError implements Exception {
  const VisionFootballError(this.message);
  final String message;
}
