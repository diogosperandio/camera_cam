import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_sd_viewer/core/card_client.dart';
import 'package:open_sd_viewer/models/app_config.dart';

String fixture(String name) =>
    File('test/fixtures/ezshare/$name').readAsStringSync(encoding: latin1);

http.Response html(String body) => http.Response.bytes(
  latin1.encode(body),
  200,
  headers: <String, String>{'content-type': 'text/html;'},
);

/// Simula o EZ Share com as páginas reais capturadas do cartão.
class FakeEzShare {
  final List<Uri> requests = <Uri>[];
  final Uint8List nef = Uint8List.fromList(
    <int>[0x49, 0x49, 0x2A, 0x00, ...List<int>.filled(4096, 7)],
  );

  late final CardClient client = CardClient(
    'http://192.168.4.1',
    MockClient(handle),
  )..updateCardType(CardType.ezShare);

  Future<http.Response> handle(http.Request request) async {
    requests.add(request.url);
    final query = request.url.queryParameters;
    switch (request.url.path) {
      case '/client':
        return html(fixture('version.xml'));
      case '/photo':
        final folder = query['fdir'];
        final videos = query['ftype'] == '1';
        if (folder == '100CASIO') return html(fixture('photo_100CASIO_vazia.html'));
        return html(
          fixture(videos ? 'videos_101NC1S1.html' : 'photo_101NC1S1.html'),
        );
      case '/download':
        if (query['fname'] != 'DSC_6170.NEF' || query['fdir'] != '101NC1S1') {
          return http.Response('<H1>404 Not Found</H1>', 404);
        }
        final range = request.headers['range'];
        if (range != null) {
          final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
          final start = int.parse(match.group(1)!);
          final end = math.min(int.parse(match.group(2)!), nef.length - 1);
          return http.Response.bytes(
            nef.sublist(start, end + 1),
            206,
            headers: <String, String>{
              'content-type': 'application/octet-stream',
              'content-range': 'bytes $start-$end/${nef.length}',
            },
          );
        }
        return http.Response.bytes(
          nef,
          200,
          headers: <String, String>{'content-type': 'application/octet-stream'},
        );
      case '/thumbnail':
        return http.Response.bytes(
          <int>[0xFF, 0xD8, 1, 2, 3],
          200,
          headers: <String, String>{'content-type': 'image/jpeg'},
        );
    }
    return html(fixture('dir_redirect.html'));
  }
}

void main() {
  test('the root has only DCIM; DCIM lists photo and video folders', () async {
    final card = FakeEzShare();

    final root = await card.client.listDir('/');
    final dcim = await card.client.listDir('/DCIM');

    expect(root.single.fullPath, '/DCIM');
    expect(root.single.isDir, isTrue);
    expect(dcim.map((item) => item.name), <String>[
      '100CASIO',
      '101NC1S1',
      'CANONMSC',
      'STREAM',
    ]);
    expect(dcim.every((item) => item.isDir), isTrue);
    expect(
      card.requests.every((uri) => uri.path != '/dir'),
      isTrue,
      reason: 'este firmware não tem /dir',
    );
  });

  test('a folder lists photos and videos together, sorted by name', () async {
    final card = FakeEzShare();

    final items = await card.client.listDir('/DCIM/101NC1S1');

    expect(items.map((item) => item.name), <String>[
      'DSC_6167.MOV',
      'DSC_6168.MOV',
      'DSC_6169.NEF',
      'DSC_6170.NEF',
      'DSC_6171.MOV',
    ]);
    expect(items.every((item) => item.sizeIsApproximate), isTrue);
    final photoRequest = card.requests.firstWhere(
      (uri) => uri.queryParameters['ftype'] == '0',
    );
    expect(photoRequest.queryParameters['fdir'], '101NC1S1');
  });

  test('an empty folder lists nothing', () async {
    final card = FakeEzShare();
    expect(await card.client.listDir('/DCIM/100CASIO'), isEmpty);
  });

  test('downloads RAW files through download?fname=&fdir=', () async {
    final card = FakeEzShare();

    final bytes = await card.client.download(
      '/DCIM/101NC1S1/DSC_6170.NEF',
      sizeHint: 8 * 1024 * 1024,
    );

    expect(bytes, card.nef);
    final uri = card.requests.last;
    expect(uri.path, '/download');
    expect(uri.queryParameters['fname'], 'DSC_6170.NEF');
    expect(uri.queryParameters['fdir'], '101NC1S1');
  });

  test('HTTP 404 means the file is gone', () async {
    final card = FakeEzShare();

    expect(
      card.client.download('/DCIM/101NC1S1/ZZZZ9999.JPG'),
      throwsA(isA<CardFileNotFoundException>()),
    );
  });

  test('reads parts of a RAW file with Range', () async {
    final card = FakeEzShare();

    final head = await card.client.readHead(
      '/DCIM/101NC1S1/DSC_6170.NEF',
      start: 0,
      length: 64,
    );

    expect(head.bytes, card.nef.sublist(0, 64));
    expect(head.totalSize, card.nef.length);
  });

  test('thumbnails use ftype=1 for videos', () async {
    final card = FakeEzShare();

    expect(await card.client.thumbnail('/DCIM/101NC1S1/DSC_6170.NEF'), isNotNull);
    expect(card.requests.last.queryParameters['ftype'], '0');
    await card.client.thumbnail('/DCIM/101NC1S1/DSC_6171.MOV');
    expect(card.requests.last.queryParameters['ftype'], '1');
    expect(card.requests.last.path, '/thumbnail');
  });

  test('ping uses the version command', () async {
    final card = FakeEzShare();

    expect(await card.client.ping(), isTrue);
    expect(card.requests.single.path, '/client');
  });

  test('deleting is not supported and makes no request', () async {
    final card = FakeEzShare();

    expect(await card.client.isUploadEnabled(), isFalse);
    await expectLater(
      card.client.deleteFile('/DCIM/101NC1S1/DSC_6170.NEF'),
      throwsA(isA<CardUnsupportedException>()),
    );
    await expectLater(
      card.client.deleteEmptyFolder('/DCIM/100CASIO'),
      throwsA(isA<CardUnsupportedException>()),
    );
    expect(card.requests, isEmpty);
  });

  test('the welcome redirect page is an error, not an empty folder', () async {
    final client = CardClient(
      'http://192.168.4.1',
      MockClient((_) async => html(fixture('dir_redirect.html'))),
    )..updateCardType(CardType.ezShare);

    expect(
      client.listDir('/DCIM'),
      throwsA(isA<CardParseException>()),
    );
  });
}
