import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notebooks/update.dart';

void main() {
  late Future<http.Response> Function() server;
  UpdateChecker checker(String build) => UpdateChecker(
    baseUri: Uri.parse('http://notebooks.test/'),
    build: build,
    client: MockClient((_) => server()),
  );
  Future<http.Response> Function() has(String build) =>
      () async => http.Response('{"app":"notebooks","build":"$build"}', 200);

  test('notices another build on the server, and survives no answer', () async {
    final updates = checker('1');
    server = has('1');
    await updates.check();
    expect(updates.available.value, isFalse);
    for (final other in <Future<http.Response> Function()>[
      () async => throw http.ClientException('offline'),
      () async => http.Response('', 502),
      () async => http.Response('<html>', 200),
      () async => http.Response('{"app":"notebooks"}', 200),
    ]) {
      server = other;
      await updates.check();
      expect(updates.available.value, isFalse);
    }
    server = has('2');
    await updates.check();
    expect(updates.available.value, isTrue);
  });

  test('a build without a number never asks to update', () async {
    final updates = checker('');
    server = has('2');
    await updates.check();
    expect(updates.available.value, isFalse);
  });
}
