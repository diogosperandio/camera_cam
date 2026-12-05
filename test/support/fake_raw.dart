import 'dart:typed_data';

/// Arquivo RAW sintético no formato TIFF usado pela Nikon (NEF):
/// IFD0 (orientação + SubIFDs) no início, e um SubIFD FORA dos primeiros
/// 64 KB que aponta para a prévia JPEG, como no NEF real da Nikon 1 S1.
class FakeRaw {
  FakeRaw._(this.bytes, this.jpeg);

  final Uint8List bytes;
  final Uint8List jpeg;

  static const int subIfdOffset = 70000;
  static const int jpegOffset = 100000;

  factory FakeRaw({
    bool littleEndian = true,
    int orientation = 6,
    int jpegLength = 2000,
    int compressionOnly = 0,
    int subfileType = 1,
  }) {
    final total = jpegOffset + jpegLength + 16;
    final data = ByteData(total);
    final endian = littleEndian ? Endian.little : Endian.big;
    data.setUint8(0, littleEndian ? 0x49 : 0x4D);
    data.setUint8(1, littleEndian ? 0x49 : 0x4D);
    data.setUint16(2, 42, endian);
    data.setUint32(4, 8, endian);

    var offset = 8;
    void entry(int tag, int type, int count, int value) {
      data.setUint16(offset, tag, endian);
      data.setUint16(offset + 2, type, endian);
      data.setUint32(offset + 4, count, endian);
      if (type == 3) {
        data.setUint16(offset + 8, value, endian);
      } else {
        data.setUint32(offset + 8, value, endian);
      }
      offset += 12;
    }

    // IFD0: miniatura RGB sem compressão (ignorada), orientação e SubIFDs.
    data.setUint16(offset, 4, endian);
    offset += 2;
    entry(0x0103, 3, 1, 1);
    entry(0x0112, 3, 1, orientation);
    entry(0x014A, 4, 1, subIfdOffset);
    entry(0x8769, 4, 1, 2540);
    data.setUint32(offset, 0, endian);

    offset = subIfdOffset;
    if (compressionOnly == 0) {
      data.setUint16(offset, 2, endian);
      offset += 2;
      entry(0x0201, 4, 1, jpegOffset);
      entry(0x0202, 4, 1, jpegLength);
    } else {
      // Variante com o JPEG descrito por Compression + StripOffsets.
      data.setUint16(offset, 4, endian);
      offset += 2;
      entry(0x00FE, 4, 1, subfileType);
      entry(0x0103, 3, 1, compressionOnly);
      entry(0x0111, 4, 1, jpegOffset);
      entry(0x0117, 4, 1, jpegLength);
    }
    data.setUint32(offset, 0, endian);

    final bytes = data.buffer.asUint8List();
    bytes[jpegOffset] = 0xFF;
    bytes[jpegOffset + 1] = 0xD8;
    for (var i = 2; i < jpegLength; i++) {
      bytes[jpegOffset + i] = i & 0xFF;
    }
    return FakeRaw._(
      bytes,
      Uint8List.fromList(bytes.sublist(jpegOffset, jpegOffset + jpegLength)),
    );
  }

  /// Leitor por faixas sobre o arquivo, registrando cada leitura.
  Future<Uint8List> read(int start, int length, List<(int, int)> log) async {
    log.add((start, length));
    final end = start + length > bytes.length ? bytes.length : start + length;
    return Uint8List.fromList(bytes.sublist(start, end));
  }
}
