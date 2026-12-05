import 'dart:math' as math;
import 'dart:typed_data';

/// Lê [length] bytes a partir de [start] (ex.: download parcial do cartão).
typedef RangeReader = Future<Uint8List> Function(int start, int length);

class RawPreview {
  const RawPreview({required this.jpeg, required this.orientation});

  /// JPEG embutido no arquivo RAW.
  final Uint8List jpeg;

  /// Orientação EXIF (1..8) do IFD0 do RAW; a prévia embutida costuma não ter.
  final int orientation;
}

const int rawPreviewMaxBytes = 6 * 1024 * 1024;
const int _headLength = 65536;
const int _chunkLength = 16384;
const int _maxIfds = 16;

/// Extrai a maior prévia JPEG de um RAW baseado em TIFF (NEF, CR2, ARW, DNG…)
/// lendo apenas trechos do arquivo. Devolve null se o formato não for
/// reconhecido ou não houver prévia utilizável. Nunca lança por dados ruins.
Future<RawPreview?> extractRawPreview(RangeReader read, {int? fileSize}) async {
  final source = _RangeSource(read, fileSize);
  try {
    final header = await source.bytes(0, 8);
    final bool little;
    if (header[0] == 0x49 && header[1] == 0x49) {
      little = true;
    } else if (header[0] == 0x4D && header[1] == 0x4D) {
      little = false;
    } else {
      return null;
    }
    if (_u16(header, 2, little) != 42) return null;

    final firstIfd = _u32(header, 4, little);
    var orientation = 1;
    final candidates = <_Embedded>[];
    final visited = <int>{};
    final queue = <int>[firstIfd];

    while (queue.isNotEmpty && visited.length < _maxIfds) {
      final offset = queue.removeAt(0);
      if (offset < 8 || !visited.add(offset)) continue;
      final count = _u16(await source.bytes(offset, 2), 0, little);
      if (count == 0 || count > 512) continue;
      final entries = await source.bytes(offset + 2, count * 12 + 4);

      int? jpegOffset;
      int? jpegLength;
      int? compression;
      int? stripOffset;
      int? stripLength;
      int? subfileType;
      for (var i = 0; i < count; i++) {
        final entry = i * 12;
        final tag = _u16(entries, entry, little);
        final type = _u16(entries, entry + 2, little);
        final valueCount = _u32(entries, entry + 4, little);
        final value = type == 3
            ? _u16(entries, entry + 8, little)
            : _u32(entries, entry + 8, little);
        switch (tag) {
          case 0x00FE:
            subfileType = value;
          case 0x0103:
            compression = value;
          case 0x0111:
            if (valueCount == 1) stripOffset = value;
          case 0x0117:
            if (valueCount == 1) stripLength = value;
          case 0x0201:
            jpegOffset = value;
          case 0x0202:
            jpegLength = value;
          case 0x0112:
            if (offset == firstIfd && value >= 1 && value <= 8) {
              orientation = value;
            }
          case 0x014A:
            if (valueCount == 1) {
              queue.add(value);
            } else if (type == 4 || type == 13) {
              final pointers = await source.bytes(
                value,
                4 * math.min(valueCount, 8),
              );
              for (var k = 0; k < math.min(valueCount, 8); k++) {
                queue.add(_u32(pointers, 4 * k, little));
              }
            }
        }
      }

      if (jpegOffset != null && jpegLength != null) {
        candidates.add(_Embedded(jpegOffset, jpegLength));
      } else if (stripOffset != null &&
          stripLength != null &&
          (compression == 6 || (compression == 7 && subfileType == 1))) {
        // Compression 7 com subfileType 0 é o RAW em JPEG sem perdas (DNG).
        candidates.add(_Embedded(stripOffset, stripLength));
      }

      final next = _u32(entries, count * 12, little);
      if (next != 0) queue.add(next);
    }

    candidates
      ..removeWhere(
        (c) =>
            c.length < 1024 ||
            c.length > rawPreviewMaxBytes ||
            (fileSize != null && c.offset + c.length > fileSize),
      )
      ..sort((a, b) => b.length.compareTo(a.length));

    for (final candidate in candidates) {
      final jpeg = await read(candidate.offset, candidate.length);
      if (jpeg.length == candidate.length &&
          jpeg[0] == 0xFF &&
          jpeg[1] == 0xD8) {
        return RawPreview(jpeg: jpeg, orientation: orientation);
      }
    }
    return null;
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
}

class _Embedded {
  const _Embedded(this.offset, this.length);
  final int offset;
  final int length;
}

/// Junta leituras próximas: o primeiro pedido traz 64 KB, os demais 16 KB.
class _RangeSource {
  _RangeSource(this._read, this._fileSize);

  final RangeReader _read;
  final int? _fileSize;
  final List<({int start, Uint8List data})> _chunks =
      <({int start, Uint8List data})>[];

  Future<Uint8List> bytes(int offset, int length) async {
    if (offset < 0 || length < 0) throw RangeError('Intervalo inválido.');
    for (final chunk in _chunks) {
      if (offset >= chunk.start &&
          offset + length <= chunk.start + chunk.data.length) {
        final start = offset - chunk.start;
        return Uint8List.sublistView(chunk.data, start, start + length);
      }
    }
    var fetch = math.max(length, _chunks.isEmpty ? _headLength : _chunkLength);
    if (_fileSize case final size?) {
      if (offset + length > size) throw RangeError('Além do fim do arquivo.');
      fetch = math.min(fetch, size - offset);
    }
    final data = await _read(offset, fetch);
    if (data.length < length) throw RangeError('Leitura incompleta.');
    _chunks.add((start: offset, data: data));
    return Uint8List.sublistView(data, 0, length);
  }
}

int _u16(Uint8List b, int o, bool little) =>
    little ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];

int _u32(Uint8List b, int o, bool little) => little
    ? b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)
    : (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
