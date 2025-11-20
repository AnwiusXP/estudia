import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class CodeGenerationResult {
	final bool success;
	final String? code;
	final String? error;

	CodeGenerationResult({required this.success, this.code, this.error});

	factory CodeGenerationResult.fromJson(Map<String, dynamic> j) {
		return CodeGenerationResult(
			success: j['success'] == true,
			code: j['code'] as String?,
			error: j['error'] as String?,
		);
	}
}

class CodeGeneratorService {
	/// Base URL of your backend, e.g. https://api.example.com
	final Uri baseUri;

	/// Optional default timeout for requests.
	final Duration timeout;

	CodeGeneratorService({required this.baseUri, this.timeout = const Duration(seconds: 15)});

	/// Sends [payload] as JSON to POST /generate-code and returns a [CodeGenerationResult].
	///
	/// [payload] must be encodable to JSON (Map<String, dynamic> or encodable object).
	Future<CodeGenerationResult> generateCode(Map<String, dynamic> payload) async {
		final uri = baseUri.replace(path: _joinPath(baseUri.path, 'generate-code'));

		try {
			final body = jsonEncode(payload);
			if (kDebugMode) {
				// Helpful log while debugging
				debugPrint('CodeGeneratorService: POST $uri');
				debugPrint('Payload: $body');
			}

			final response = await http
					.post(uri, headers: {'Content-Type': 'application/json'}, body: body)
					.timeout(timeout);

			if (response.statusCode >= 200 && response.statusCode < 300) {
				final decoded = jsonDecode(response.body);
				if (decoded is Map<String, dynamic>) {
					return CodeGenerationResult.fromJson(decoded);
				} else {
					return CodeGenerationResult(success: false, error: 'Malformed response');
				}
			}

			return CodeGenerationResult(success: false, error: 'HTTP ${response.statusCode}: ${response.reasonPhrase}');
		} on TimeoutException catch (_) {
			return CodeGenerationResult(success: false, error: 'Request timed out');
		} on http.ClientException catch (e) {
			return CodeGenerationResult(success: false, error: 'Network error: ${e.message}');
		} catch (e) {
			return CodeGenerationResult(success: false, error: e.toString());
		}
	}

	String _joinPath(String base, String add) {
		if (base.endsWith('/')) base = base.substring(0, base.length - 1);
		if (!add.startsWith('/')) add = '/$add';
		return '$base$add';
	}

// Simple usage example (don't call from top-level in production):
// final svc = CodeGeneratorService(baseUri: Uri.parse('https://api.example.com'));
// final res = await svc.generateCode({'prompt': 'Create a Flutter widget that ...'});

}
