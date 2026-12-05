import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

class ThreeDService {
  static const String baseUrl =
      'https://jarvis-assistant-backend.onrender.com';

  Future<String> generateModel(String prompt) async {
    if (prompt.trim().isEmpty) {
      throw Exception('Please enter a 3D model description.');
    }

    final totalStopwatch = Stopwatch()..start();

    final response = await http
        .post(
          Uri.parse('$baseUrl/generate-3d'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'prompt': prompt.trim()}),
        )
        .timeout(const Duration(seconds: 60));

    final data = _decodeResponse(response.body);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = _findString(data, ['error', 'message']);
      throw Exception(message ?? '3D generation request failed.');
    }

    final directUrl = _findString(data, [
      'url', 'model_url', 'modelUrl', 'glb_url', 'glbUrl', 'download_url'
    ]);

    if (_isValidModelUrl(directUrl) && directUrl != null) {
      return directUrl;
    }

    final job = _findString(data, ['job', 'job_id', 'jobId']);

    if (job == null) {
      final message = _findString(data, ['error', 'message']);
      throw Exception(message ?? '3D API response did not contain a job ID.');
    }

    var retryAfterSeconds = data is Map
        ? (data['retryAfter'] is num
            ? (data['retryAfter'] as num).toInt()
            : int.tryParse(data['retryAfter']?.toString() ?? '') ?? 5)
        : 5;

    for (int attempt = 0; attempt < 60; attempt++) {
      final remaining = const Duration(minutes: 5) -
          totalStopwatch.elapsed;
      if (remaining <= Duration.zero) break;

      final delaySeconds = retryAfterSeconds.clamp(2, 30).toInt();
      final requestedDelay = Duration(seconds: delaySeconds);

      if (requestedDelay >= remaining) {
        await Future.delayed(remaining);
        break;
      }

      await Future.delayed(requestedDelay);

      final remainingAfterDelay = const Duration(minutes: 5) -
          totalStopwatch.elapsed;
      if (remainingAfterDelay <= Duration.zero) break;

      final requestTimeout =
          remainingAfterDelay < const Duration(seconds: 30)
              ? remainingAfterDelay
              : const Duration(seconds: 30);

      final statusResponse = await http
          .get(
            Uri.parse('$baseUrl/generate-3d/status')
                .replace(queryParameters: {'job': job}),
          )
          .timeout(requestTimeout);

      if (statusResponse.statusCode < 200 ||
          statusResponse.statusCode >= 300) {
        final errorData = _decodeResponse(statusResponse.body);
        final message = _findString(errorData, ['error', 'message']);
        throw Exception(message ?? 'Could not check 3D model status.');
      }

      final statusData = _decodeResponse(statusResponse.body);
      final status = _findString(statusData, ['status'])?.toLowerCase();
      final apiError = _findString(statusData, ['error']);

      if (status == 'failed' || status == 'error' || apiError != null) {
        throw Exception(apiError ?? '3D model generation failed.');
      }

      final modelUrl = _findString(statusData, [
        'url', 'model_url', 'modelUrl', 'glb_url', 'glbUrl', 'download_url'
      ]);

      if (_isValidModelUrl(modelUrl) && modelUrl != null) {
        return modelUrl;
      }

      final nextRetryValue =
          statusData is Map ? statusData['retryAfter'] : null;
      retryAfterSeconds = nextRetryValue is num
          ? nextRetryValue.toInt()
          : int.tryParse(nextRetryValue?.toString() ?? '') ?? 5;
    }

    throw Exception('3D model generation timed out.');
  }

  bool _isValidModelUrl(String? value) {
    if (value == null || value.isEmpty) return false;
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty;
  }

  dynamic _decodeResponse(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      final text = body.trim();
      return text.isEmpty
          ? <String, dynamic>{}
          : <String, dynamic>{"message": text};
    }
  }

  String? _findString(dynamic data, List<String> keys) {
    if (data is Map) {
      for (final key in keys) {
        final value = data[key];
        if (value is String && value.isNotEmpty) return value;
      }

      for (final value in data.values) {
        final result = _findString(value, keys);
        if (result != null) return result;
      }
    } else if (data is List) {
      for (final value in data) {
        final result = _findString(value, keys);
        if (result != null) return result;
      }
    }

    return null;
  }
}
