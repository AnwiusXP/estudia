import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ActivitiesResult {
  final bool ok;
  final List<Map<String, dynamic>> activities;
  final String? error;
  final String? rawText;

  ActivitiesResult({
    required this.ok,
    required this.activities,
    this.error,
    this.rawText,
  });
}

class ActivitiesService {
  final Uri baseUri;
  final Duration timeout;

  ActivitiesService({required this.baseUri, this.timeout = const Duration(seconds: 90)});

  Future<ActivitiesResult> generateActivities(Map<String, dynamic> payload) async {
    final uri = baseUri.replace(path: _joinPath(baseUri.path, 'generate-code'));
    try {
      if (kDebugMode) {
        debugPrint('ActivitiesService POST $uri');
        debugPrint('Payload: ${jsonEncode(payload)}');
      }
      final resp = await http
          .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(payload))
          .timeout(timeout);

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final body = jsonDecode(resp.body);

        if (body is Map && body['activities'] is List) {
          final list = (body['activities'] as List)
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
          return ActivitiesResult(ok: true, activities: list);
        }
        if (body is Map && body['text'] is String) {
          return ActivitiesResult(ok: true, activities: const [], rawText: body['text'] as String);
        }
        return ActivitiesResult(ok: false, activities: const [], error: 'Respuesta inesperada del servidor');
      }

      return ActivitiesResult(ok: false, activities: const [], error: 'HTTP ${resp.statusCode}: ${resp.reasonPhrase}');
    } on TimeoutException {
      return ActivitiesResult(ok: false, activities: const [], error: 'Tiempo de espera agotado. Intenta con menos actividades o reintenta.');
    } on http.ClientException catch (e) {
      return ActivitiesResult(ok: false, activities: const [], error: 'Error de red: ${e.message}');
    } catch (e) {
      return ActivitiesResult(ok: false, activities: const [], error: e.toString());
    }
  }

  String _joinPath(String base, String add) {
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    if (!add.startsWith('/')) add = '/$add';
    return '$base$add';
  }
}
