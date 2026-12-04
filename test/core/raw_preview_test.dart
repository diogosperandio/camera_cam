import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_sd_viewer/core/raw_preview.dart';

import '../support/fake_raw.dart';

void main() {
  test('extracts the embedded JPEG from a SubIFD outside the first 64 KB', () async {
    final raw = FakeRaw();
    final reads = <(int, int)>[];

    final preview = await extractRawPreview(
      (start, length) => raw.read(start, length, reads),
      fileSize: raw.bytes.length,
    );

    expect(preview, isNotNull);
    expect(preview!.jpeg, raw.jpeg);
    expect(preview.orientation, 6);
    // Cabeçalho (64 KB) + SubIFD + JPEG: poucas leituras, porque cada salto
    // custa ~1 s no EZ Share.
    expect(reads.length, 3);
    expect(reads.first, (0, 65536));
    expect(reads[1].$1, FakeRaw.subIfdOffset);
    expect(reads.last, (FakeRaw.jpegOffset, 2000));
  });

  test('reads big-endian (MM) files', () async {
    final raw = FakeRaw(littleEndian: false, orientation: 8);

    final preview = await extractRawPreview(
      (start, length) => raw.read(start, length, <(int, int)>[]),
      fileSize: raw.bytes.length,
    );

    expect(preview?.jpeg, raw.jpeg);
    expect(preview?.orientation, 8);
  });

  test('accepts a JPEG described by Compression 6 and StripOffsets', () async {
    final raw = FakeRaw(compressionOnly: 6);

    final preview = await extractRawPreview(
      (start, length) => raw.read(start, length, <(int, int)>[]),
    );

    expect(preview?.jpeg, raw.jpeg);
  });

  test('ignores lossless-JPEG raw data (Compression 7, subfileType 0)', () async {
    final raw = FakeRaw(compressionOnly: 7, subfileType: 0);

    final preview = await extractRawPreview(
      (start, length) => raw.read(start, length, <(int, int)>[]),
    );

    expect(preview, isNull);
  });

  test('returns null for files that are not TIFF', () async {
    final notTiff = Uint8List.fromList(List<int>.filled(1024, 0x41));

    final preview = await extractRawPreview(
      (start, length) async => Uint8List.sublistView(
        notTiff,
        start,
        math.min(start + length, notTiff.length),
      ),
      fileSize: notTiff.length,
    );

    expect(preview, isNull);
  });

  test('returns null when the preview lies beyond the file size', () async {
    final raw = FakeRaw();

    final preview = await extractRawPreview(
      (start, length) => raw.read(start, length, <(int, int)>[]),
      fileSize: FakeRaw.jpegOffset + 100,
    );

    expect(preview, isNull);
  });

  test('rejects previews larger than the limit without reading them', () async {
    final raw = FakeRaw(jpegLength: 2000);
    final reads = <(int, int)>[];
    // Declara um JPEG de 7 MB no SubIFD.
    final patched = Uint8List.fromList(raw.bytes);
    final view = ByteData.sublistView(patched);
    view.setUint32(
      FakeRaw.subIfdOffset + 2 + 12 + 8,
      7 * 1024 * 1024,
      Endian.little,
    );

    final preview = await extractRawPreview((start, length) async {
      reads.add((start, length));
      final end = math.min(start + length, patched.length);
      return Uint8List.fromList(patched.sublist(start, end));
    });

    expect(preview, isNull);
    expect(reads.any((read) => read.$1 == FakeRaw.jpegOffset), isFalse);
  });
}
