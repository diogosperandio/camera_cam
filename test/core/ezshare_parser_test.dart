import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_sd_viewer/core/ezshare_parser.dart';

/// Páginas reais do cartão EZ Share (firmware LZ1001EDPG 4.4.0).
String fixture(String name) =>
    File('test/fixtures/ezshare/$name').readAsStringSync(encoding: latin1);

void main() {
  test('lists the DCIM folders of the gallery page', () {
    expect(parseEzShareFolders(fixture('photo_101NC1S1.html')), <String>[
      '100CASIO',
      '101NC1S1',
      'CANONMSC',
    ]);
    // A página de vídeos mostra também a pasta STREAM.
    expect(parseEzShareFolders(fixture('videos_101NC1S1.html')), <String>[
      '100CASIO',
      '101NC1S1',
      'CANONMSC',
      'STREAM',
    ]);
  });

  test('reads photos with approximate size and FAT date', () {
    final items = parseEzShareGallery(
      fixture('photo_101NC1S1.html'),
      '/DCIM/101NC1S1',
    );

    expect(items.map((item) => item.name), <String>[
      'DSC_6170.NEF',
      'DSC_6169.NEF',
    ]);
    final first = items.first;
    expect(first.fullPath, '/DCIM/101NC1S1/DSC_6170.NEF');
    expect(first.isRaw, isTrue);
    expect(first.sizeIsApproximate, isTrue);
    expect(first.size, (8.0 * 1024 * 1024).round());
    expect(first.dateTime, DateTime(2013, 6, 28, 5, 51, 24));
    expect(items[1].size, (7.5 * 1024 * 1024).round());
    expect(items[1].dateTime, DateTime(2013, 6, 28, 5, 51, 20));
  });

  test('reads videos, using the "Created" date when there is no time', () {
    final items = parseEzShareGallery(
      fixture('videos_101NC1S1.html'),
      '/DCIM/101NC1S1',
    );

    expect(items.map((item) => item.name), <String>[
      'DSC_6171.MOV',
      'DSC_6168.MOV',
      'DSC_6167.MOV',
    ]);
    expect(items.first.isVideo, isTrue);
    expect(items.first.size, (50.9 * 1024 * 1024).round());
    expect(items.first.dateTime, DateTime(2013, 6, 28));
  });

  test('an empty folder has no items and one page', () {
    final html = fixture('photo_100CASIO_vazia.html');
    expect(parseEzShareGallery(html, '/DCIM/100CASIO'), isEmpty);
    expect(parseEzShareAllPage(html), 1);
  });

  test('recognizes the welcome redirect returned for unknown URLs', () {
    expect(isEzShareRedirectPage(fixture('dir_redirect.html')), isTrue);
    expect(isEzShareRedirectPage(fixture('photo_101NC1S1.html')), isFalse);
  });

  test('decodes the FAT time parameter', () {
    expect(decodeEzShareTime(1121726060), DateTime(2013, 6, 28, 5, 51, 24));
    expect(decodeEzShareTime(0), isNull);
  });
}
