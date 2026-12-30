import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_streamer/services/streaming_server.dart';

void main() {
  late Directory tempDir;
  late File sampleFile;
  late StreamingServer server;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ms_stream_test_');
    sampleFile = File('${tempDir.path}/clip_<img src=x>&test.mp4');
    await sampleFile.writeAsBytes(List<int>.generate(100, (i) => i));
    server = StreamingServer();
    await server.startServer(sampleFile.path, port: 0);
  });

  tearDown(() async {
    await server.stopServer();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('escapes HTML special characters in player page title and filename', () async {
    final client = HttpClient();
    try {
      final req = await client.get('127.0.0.1', server.port, '/');
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      expect(res.statusCode, 200);
      expect(body, isNot(contains('<img src=x>')));
      expect(body, contains('&lt;img src=x&gt;&amp;test.mp4'));
    } finally {
      client.close(force: true);
    }
  });

  test('clamps over-end Range requests and returns 416 for out-of-bounds ranges', () async {
    final client = HttpClient();
    try {
      // Valid partial range
      final req1 = await client.get('127.0.0.1', server.port, '/stream');
      req1.headers.set('Range', 'bytes=10-19');
      final res1 = await req1.close();
      final bytes1 = await res1.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(res1.statusCode, 206);
      expect(res1.headers.value('content-range'), 'bytes 10-19/100');
      expect(bytes1.length, 10);

      // Over-end range should clamp to fileSize - 1
      final req2 = await client.get('127.0.0.1', server.port, '/stream');
      req2.headers.set('Range', 'bytes=90-9999');
      final res2 = await req2.close();
      final bytes2 = await res2.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(res2.statusCode, 206);
      expect(res2.headers.value('content-range'), 'bytes 90-99/100');
      expect(bytes2.length, 10);

      // Out-of-bounds start should return 416
      final req3 = await client.get('127.0.0.1', server.port, '/stream');
      req3.headers.set('Range', 'bytes=500-600');
      final res3 = await req3.close();
      await res3.drain<void>();
      expect(res3.statusCode, 416);
      expect(res3.headers.value('content-range'), 'bytes */100');
    } finally {
      client.close(force: true);
    }
  });
}
