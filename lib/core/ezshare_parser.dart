import 'dart:convert';

import 'package:open_sd_viewer/models/card_item.dart';

/// Leitura das páginas da galeria do cartão EZ Share (firmware LZ1001EDPG 4.4.0).
///
/// Este firmware não tem listagem de diretórios: pastas e arquivos só aparecem
/// nas páginas HTML /photo (ftype=0 fotos, ftype=1 vídeos). As pastas são as
/// subpastas de /DCIM, numa lista plana.

final RegExp _folderDiv = RegExp(r'<div id="folder\d+"[^>]*>([\s\S]*?)</div>');
final RegExp _itemBlock = RegExp(r'<div class="lscU"');
final RegExp _checkboxValue = RegExp(
  r'value="fname=([^&"]+)&(?:amp;)?fdir=([^&"]+)',
);
final RegExp _downloadLink = RegExp(
  r'download\?fname=([^&"]+)&(?:amp;)?fdir=([^&"]+)',
);
final RegExp _fileSize = RegExp(
  r'File size[^0-9]*([0-9]+(?:\.[0-9]+)?)\s*(GB|MB|KB|B)\b',
);
final RegExp _thumbnailTime = RegExp(r'thumbnail\?[^"]*?[?&]time=(\d+)');
final RegExp _created = RegExp(r'Created:\s*(\d{1,2})/(\d{1,2})/(\d{4})');
final RegExp _allPage = RegExp(r'name="allpage" value="(\d+)"');
final RegExp _tag = RegExp(r'<[^>]*>');
final RegExp _whitespace = RegExp(r'\s');

/// Nomes das pastas de /DCIM listadas na página (a atual e as demais).
List<String> parseEzShareFolders(String html) {
  final names = <String>{};
  for (final match in _folderDiv.allMatches(html)) {
    final text = _decodeEntities(
      match.group(1)!.replaceAll(_tag, ''),
    ).trim();
    if (text.isNotEmpty && !_whitespace.hasMatch(text)) {
      names.add(text);
    }
  }
  return names.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Arquivos de uma página da galeria. [parentPath] é o caminho do app
/// (ex.: "/DCIM/101NC1S1").
List<CardItem> parseEzShareGallery(String html, String parentPath) {
  final items = <CardItem>[];
  final blocks = html.split(_itemBlock);
  for (final block in blocks.skip(1)) {
    final names = _checkboxValue.firstMatch(block) ??
        _downloadLink.firstMatch(block);
    if (names == null) continue;
    final name = _decodeName(names.group(1)!);
    if (name.isEmpty) continue;

    final size = _fileSize.firstMatch(block);
    final time = _thumbnailTime.firstMatch(block);
    final created = _created.firstMatch(block);
    items.add(
      CardItem(
        name: name,
        parentPath: parentPath,
        size: size == null ? 0 : _approximateBytes(size.group(1)!, size.group(2)!),
        isDir: false,
        dateTime: time != null
            ? decodeEzShareTime(int.parse(time.group(1)!))
            : (created != null ? _createdDate(created) : null),
        sizeIsApproximate: true,
      ),
    );
  }
  return items;
}

/// Total de páginas da galeria (1 quando a página não informa).
int parseEzShareAllPage(String html) {
  final match = _allPage.firstMatch(html);
  final pages = match == null ? 1 : int.tryParse(match.group(1)!) ?? 1;
  return pages < 1 ? 1 : pages;
}

/// A página de redirecionamento devolvida com status 200 para URLs que o
/// firmware não conhece (ex.: /dir?dir=A:).
bool isEzShareRedirectPage(String html) => html.contains('REDIRECTFORM');

/// O parâmetro time da galeria é data e hora FAT compactadas (data<<16 | hora).
DateTime? decodeEzShareTime(int value) {
  final date = value >> 16;
  final time = value & 0xFFFF;
  final year = (date >> 9) + 1980;
  final month = (date >> 5) & 0x0F;
  final day = date & 0x1F;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final hour = time >> 11;
  final minute = (time >> 5) & 0x3F;
  final second = (time & 0x1F) * 2;
  if (hour > 23 || minute > 59 || second > 59) return null;
  return DateTime(year, month, day, hour, minute, second);
}

DateTime? _createdDate(RegExpMatch match) {
  final month = int.parse(match.group(1)!);
  final day = int.parse(match.group(2)!);
  final year = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return DateTime(year, month, day);
}

int _approximateBytes(String number, String unit) {
  final value = double.tryParse(number) ?? 0;
  final multiplier = switch (unit) {
    'GB' => 1024 * 1024 * 1024,
    'MB' => 1024 * 1024,
    'KB' => 1024,
    _ => 1,
  };
  return (value * multiplier).round();
}

String _decodeName(String raw) {
  final decoded = _decodeEntities(raw);
  try {
    return Uri.decodeQueryComponent(decoded, encoding: latin1).trim();
  } catch (_) {
    return decoded.trim();
  }
}

String _decodeEntities(String text) => text
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"');
