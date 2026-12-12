import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Which build this is, set by `tool/bundle.sh`; empty in other builds.
const appBuild = String.fromEnvironment('APP_BUILD');

/// Notices when the server has another build of the app than the one
/// running. On a slow connection the service worker opens the saved copy,
/// and an app on the Home Screen can stay open for days, so without this an
/// old version can run unnoticed.
class UpdateChecker {
  UpdateChecker({
    required Uri baseUri,
    this.build = appBuild,
    http.Client? client,
  }) : _ping = baseUri.resolve('api/ping'),
       _client = client ?? http.Client();

  final String build;
  final Uri _ping;
  final http.Client _client;
  Timer? _timer;

  /// Whether the server has another build.
  final available = ValueNotifier<bool>(false);

  /// Checks now and every minute.
  void start() {
    if (build.isEmpty) return;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => check());
    check();
  }

  Future<void> check() async {
    if (build.isEmpty) return;
    try {
      final res = await _client.get(_ping);
      if (res.statusCode != 200) return;
      if (jsonDecode(res.body) case {
        'app': 'notebooks',
        'build': final String latest,
      }) {
        available.value = latest != build;
      }
    } catch (_) {
      // Offline, or not our server: ask again later.
    }
  }

  void dispose() {
    _timer?.cancel();
    _client.close();
    available.dispose();
  }
}
