import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:open_sd_viewer/core/ezshare_parser.dart';
import 'package:open_sd_viewer/models/app_config.dart';
import 'package:open_sd_viewer/models/card_item.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

final Logger _cardLog = Logger('CardClient');

typedef DownloadProgress = void Function(int receivedBytes, int? totalBytes);

List<CardItem> parseFileList(String body, String requestedDir) {
  final lines = body.split(RegExp(r'\r?\n'));
  final firstContentLine = lines
      .map((line) => line.replaceFirst('\uFEFF', '').trim())
      .where((line) => line.isNotEmpty)
      .firstOrNull;

  if (firstContentLine != 'WLANSD_FILELIST') {
    throw const CardParseException(
      'A resposta não contém o cabeçalho WLANSD_FILELIST.',
    );
  }

  final items = <CardItem>[];
  for (final rawLine in lines) {
    final line = rawLine.replaceFirst('\uFEFF', '').trim();
    if (line.isEmpty || line == 'WLANSD_FILELIST') {
      continue;
    }

    final fields = line.split(',');
    if (fields.length < 6) {
      throw CardParseException('Linha inválida na lista de arquivos: $line');
    }

    try {
      final trailingFieldsStart = fields.length - 4;
      final directory = fields.first.trim();
      final name = fields.sublist(1, trailingFieldsStart).join(',').trim();
      if (name.isEmpty) {
        throw const FormatException('O nome do item está vazio.');
      }

      final size = int.parse(fields[trailingFieldsStart].trim());
      final attribute = int.parse(fields[trailingFieldsStart + 1].trim());
      final fatDate = int.parse(fields[trailingFieldsStart + 2].trim());
      final fatTime = int.parse(fields[trailingFieldsStart + 3].trim());
      items.add(
        CardItem(
          name: name,
          parentPath: directory.isEmpty ? requestedDir : directory,
          size: size,
          isDir: attribute & 0x10 != 0,
          dateTime: _decodeFatDateTime(fatDate, fatTime),
        ),
      );
    } on FormatException catch (error) {
      throw CardParseException(
        'Linha inválida na lista de arquivos: $line (${error.message})',
      );
    }
  }

  items.sort((first, second) {
    if (first.isDir != second.isDir) {
      return first.isDir ? -1 : 1;
    }
    final comparison = first.name.toLowerCase().compareTo(
      second.name.toLowerCase(),
    );
    return comparison != 0 ? comparison : first.name.compareTo(second.name);
  });
  return items;
}

class CardClient {
  CardClient(String baseUrl, this._httpClient, {int maxConcurrent = 2})
    : _baseUri = Uri.parse(baseUrl),
      _requestQueue = _RequestQueue(maxConcurrent);

  static const Duration _requestTimeout = Duration(seconds: 8);
  static const Duration _deleteTimeout = Duration(seconds: 10);
  static const Duration _downloadTimeout = Duration(seconds: 60);

  Uri _baseUri;
  final http.Client _httpClient;
  final _RequestQueue _requestQueue;
  bool supportsRange = true;
  CardType _cardType = CardType.flashAir;

  /// Protocolo do cartão. O EZ Share é um servidor ainda mais fraco: uma
  /// requisição por vez.
  CardType get cardType => _cardType;

  void updateBaseUrl(String baseUrl) {
    _baseUri = Uri.parse(baseUrl);
  }

  void updateCardType(CardType type) {
    if (type == _cardType) return;
    _cardType = type;
    supportsRange = true;
    _requestQueue.maxConcurrent = type == CardType.ezShare ? 1 : 2;
  }

  bool get _ezShare => _cardType == CardType.ezShare;

  Future<List<CardItem>> listDir(String path) {
    return _requestQueue.schedule(
      () => _listDir(path),
      priority: _RequestPriority.normal,
    );
  }

  /// [sizeHint] (tamanho conhecido ou aproximado) amplia o tempo limite de
  /// arquivos grandes.
  Future<Uint8List> download(
    String path, {
    DownloadProgress? onProgress,
    int? sizeHint,
  }) {
    return _requestQueue.schedule(
      () => _download(path, onProgress, _downloadLimit(sizeHint)),
      priority: _RequestPriority.high,
    );
  }

  Future<HeadResult> readHead(
    String path, {
    int start = 0,
    int length = 65536,
    int? expectedSize,
    CancellationToken? cancellationToken,
  }) async {
    if (!supportsRange) {
      throw const CardRangeUnsupportedException();
    }
    if (start < 0 || length < 1) {
      throw ArgumentError('O intervalo solicitado é inválido.');
    }
    final result = await _requestQueue.schedule<HeadResult?>(
      () => _readHead(
        path,
        start: start,
        length: length,
        expectedSize: expectedSize,
        cancellationToken: cancellationToken,
      ),
      priority: _RequestPriority.low,
      cancellationToken: cancellationToken,
      onCancelled: () => null,
    );
    if (result == null) throw const CardRequestCancelledException();
    return result;
  }

  Future<ThumbResult?> thumbnail(
    String path, {
    CancellationToken? cancellationToken,
  }) {
    return _requestQueue.schedule<ThumbResult?>(
      () => _thumbnail(path),
      priority: _RequestPriority.low,
      cancellationToken: cancellationToken,
      onCancelled: () => null,
    );
  }

  Future<bool> ping() async {
    try {
      if (_ezShare) {
        return await _requestQueue.schedule(
          _ezPing,
          priority: _RequestPriority.normal,
        );
      }
      await listDir('/');
      return true;
    } on CardException {
      return false;
    }
  }

  Future<bool?> isUploadEnabled() {
    return _requestQueue.schedule(
      _isUploadEnabled,
      priority: _RequestPriority.normal,
    );
  }

  Future<int> countFiles(String dir) {
    return _requestQueue.schedule(
      () => _countFiles(dir),
      priority: _RequestPriority.high,
    );
  }

  Future<void> deleteEmptyFolder(String path) {
    _validateFolderDeletePath(path);
    return _requestQueue.schedule(
      () => _deleteEmptyFolder(path),
      priority: _RequestPriority.high,
    );
  }

  Future<void> deleteFile(String path, {bool writeProtect = true}) {
    _validateDeletePath(path);
    return _requestQueue.schedule(() async {
      try {
        await _deleteFile(path, writeProtect);
      } catch (error) {
        _cardLog.severe(
          'Resultado da exclusão: caminho=$path; falha; '
          'resposta indisponível ou inválida',
          error,
        );
        rethrow;
      }
    }, priority: _RequestPriority.high);
  }

  Future<List<CardItem>> _listDir(String path) async {
    if (_ezShare) return _ezListDir(path);
    final encodedPath = _encodePath(path);
    final uri = Uri.parse(
      '${_endpoint('/command.cgi')}?op=100&DIR=$encodedPath',
    );
    final response = await _get(uri, _requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      throw CardHttpException(response.statusCode, uri);
    }
    return parseFileList(response.body, path);
  }

  /// Pelo menos 60 s; arquivos grandes contam com ~100 KB/s no pior caso.
  static Duration _downloadLimit(int? sizeHint) {
    if (sizeHint == null || sizeHint <= 0) return _downloadTimeout;
    final seconds = (sizeHint / (100 * 1024)).ceil();
    return seconds > _downloadTimeout.inSeconds
        ? Duration(seconds: seconds)
        : _downloadTimeout;
  }

  Future<Uint8List> _download(
    String path,
    DownloadProgress? onProgress,
    Duration limit,
  ) async {
    final uri = _cardPathUri(path);
    final stopwatch = Stopwatch()..start();
    _cardLog.info('HTTP GET $uri');

    try {
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await _httpClient
          .send(request)
          .timeout(limit);
      if (_isRedirect(response.statusCode) ||
          (_ezShare && response.statusCode == HttpStatus.notFound)) {
        await response.stream.drain<void>();
        throw CardFileNotFoundException(uri);
      }
      if (response.statusCode != HttpStatus.ok) {
        _cardLog.warning(
          'HTTP GET $uri -> ${response.statusCode} em ${stopwatch.elapsed}',
        );
        throw CardHttpException(response.statusCode, uri);
      }

      final remaining = limit - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Tempo limite de download excedido.');
      }
      final bytes = await _readDownload(
        response,
        onProgress,
      ).timeout(remaining);
      if (!_acceptableBody(
        path,
        response.headers['content-type'],
        bytes,
        checkMagic: true,
      )) {
        throw CardFileNotFoundException(uri);
      }
      _cardLog.info(
        'HTTP GET $uri -> ${response.statusCode}, ${bytes.length} bytes '
        'em ${stopwatch.elapsed}',
      );
      return bytes;
    } on TimeoutException catch (error) {
      _cardLog.warning('Timeout HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    } on SocketException catch (error) {
      _cardLog.warning('Socket indisponível em HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    } on http.ClientException catch (error) {
      _cardLog.warning('Falha de cliente em HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    }
  }

  Future<HeadResult> _readHead(
    String path, {
    required int start,
    required int length,
    required int? expectedSize,
    required CancellationToken? cancellationToken,
  }) async {
    final uri = _cardPathUri(path);
    final end = start + length - 1;
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers[HttpHeaders.rangeHeader] = 'bytes=$start-$end';
    try {
      final response = await _httpClient.send(request).timeout(_requestTimeout);
      if (_isRedirect(response.statusCode) ||
          (_ezShare && response.statusCode == HttpStatus.notFound)) {
        await response.stream.drain<void>();
        throw CardFileNotFoundException(uri);
      }
      if (response.statusCode == HttpStatus.ok) {
        supportsRange = false;
        final bytes = await _readLimited(
          response.stream,
          length,
          cancellationToken,
        );
        if (!_acceptableBody(
          path,
          response.headers['content-type'],
          bytes,
          checkMagic: start == 0,
        )) {
          throw CardFileNotFoundException(uri);
        }
        return HeadResult(bytes: bytes, totalSize: response.contentLength);
      }
      if (response.statusCode != HttpStatus.partialContent) {
        await response.stream.drain<void>();
        throw CardHttpException(response.statusCode, uri);
      }
      final range = _parseContentRange(response.headers['content-range']);
      if (range == null || range.start != start || range.end > end) {
        await response.stream.drain<void>();
        throw const CardParseException('Content-Range inválido.');
      }
      if (expectedSize != null && range.total != expectedSize) {
        await response.stream.drain<void>();
        throw CardFileChangedException(expectedSize, range.total);
      }
      final bytes = await _readLimited(
        response.stream,
        length,
        cancellationToken,
      );
      if (bytes.length != range.end - range.start + 1) {
        throw const CardParseException('O segmento recebido está incompleto.');
      }
      if (!_acceptableBody(
        path,
        response.headers['content-type'],
        bytes,
        checkMagic: start == 0,
      )) {
        throw CardFileNotFoundException(uri);
      }
      _cardLog.info(
        'Leitura parcial $path: bytes ${range.start}-${range.end}/${range.total} '
        '(${bytes.length} bytes)',
      );
      return HeadResult(bytes: bytes, totalSize: range.total);
    } on CardException {
      rethrow;
    } on TimeoutException catch (error) {
      throw CardUnreachableException(uri, error);
    } on SocketException catch (error) {
      throw CardUnreachableException(uri, error);
    } on http.ClientException catch (error) {
      throw CardUnreachableException(uri, error);
    }
  }

  Future<ThumbResult?> _thumbnail(String path) async {
    final uri = _ezShare
        ? _ezFileUri('thumbnail', path, extra: _ezIsVideo(path) ? 'ftype=1' : 'ftype=0')
        : Uri.parse('${_endpoint('/thumbnail.cgi')}?${_encodePath(path)}');
    final response = await _get(uri, _requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      return null;
    }

    final bytes = response.bodyBytes;
    if (bytes.length < 2 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return null;
    }
    return ThumbResult(
      bytes: bytes,
      width: _positiveInt(response.headers['x-exif-width']),
      height: _positiveInt(response.headers['x-exif-height']),
      orientation: _orientation(response.headers['x-exif-orientation']),
    );
  }

  Future<bool?> _isUploadEnabled() async {
    // O EZ Share não tem como apagar arquivos pelo Wi-Fi.
    if (_ezShare) return false;
    final uri = Uri.parse('${_endpoint('/command.cgi')}?op=118');
    try {
      final response = await _get(uri, _requestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw CardHttpException(response.statusCode, uri);
      }
      return response.body.trim() == '1';
    } on CardUnreachableException {
      return null;
    }
  }

  Future<int> _countFiles(String dir) async {
    if (_ezShare) throw const CardUnsupportedException('contar arquivos');
    final uri = Uri.parse(
      '${_endpoint('/command.cgi')}?op=101&DIR=${_encodePath(dir)}',
    );
    final response = await _get(uri, _requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      throw CardHttpException(response.statusCode, uri);
    }
    final count = int.tryParse(response.body.trim());
    if (count == null || count < 0) {
      throw CardParseException(
        'Contagem de arquivos inválida para "$dir": "${response.body.trim()}".',
      );
    }
    return count;
  }

  Future<void> _deleteEmptyFolder(String path) async {
    if (_ezShare) throw const CardUnsupportedException('apagar pastas');
    _cardLog.info('Verificando pasta antes da exclusão: caminho=$path');
    final items = await _listDir(path);
    if (items.isNotEmpty) {
      _cardLog.info(
        'Exclusão de pasta recusada: caminho=$path; '
        'contagem=${items.length}; origem=listDir',
      );
      throw FolderNotEmptyException(path, items.length);
    }

    final count = await _countFiles(path);
    _cardLog.info(
      'Contagem verificada para exclusão de pasta: caminho=$path; contagem=$count',
    );
    if (count != 0) {
      throw FolderNotEmptyException(path, count);
    }

    try {
      await _deleteFile(path, true);
      _cardLog.info('Exclusão de pasta concluída: caminho=$path; contagem=0');
    } catch (error) {
      _cardLog.severe(
        'Exclusão de pasta falhou: caminho=$path; contagem=0',
        error,
      );
      rethrow;
    }
  }

  Future<void> _deleteFile(String path, bool writeProtect) async {
    if (_ezShare) throw const CardUnsupportedException('apagar arquivos');
    _cardLog.info('Tentativa de exclusão: caminho=$path');
    if (writeProtect) {
      final protectUri = Uri.parse(
        '${_endpoint('/upload.cgi')}?WRITEPROTECT=ON',
      );
      final protectResponse = await _get(protectUri, _deleteTimeout);
      _cardLog.info(
        'Preparação da exclusão: caminho=$path; '
        'status=${protectResponse.statusCode}; resposta=${protectResponse.body}',
      );
      if (protectResponse.statusCode != HttpStatus.ok) {
        _cardLog.warning(
          'Exclusão recusada na proteção: caminho=$path; '
          'status=${protectResponse.statusCode}; resposta=${protectResponse.body}',
        );
        throw CardHttpException(protectResponse.statusCode, protectUri);
      }
    }

    final deleteUri = Uri.parse(
      '${_endpoint('/upload.cgi')}?DEL=${_encodePath(path)}',
    );
    final response = await _get(deleteUri, _deleteTimeout);
    _cardLog.info(
      'Resposta da exclusão: caminho=$path; status=${response.statusCode}; '
      'resposta=${response.body}',
    );
    if (response.statusCode != HttpStatus.ok ||
        !response.body.toUpperCase().contains('SUCCESS')) {
      _cardLog.warning(
        'Exclusão falhou: caminho=$path; status=${response.statusCode}; '
        'resposta=${response.body}',
      );
      throw CardDeleteException(
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    _cardLog.info(
      'Exclusão concluída: caminho=$path; status=${response.statusCode}; '
      'resposta=${response.body}',
    );
  }

  Future<http.Response> _get(Uri uri, Duration timeout) async {
    final stopwatch = Stopwatch()..start();
    _cardLog.info('HTTP GET $uri');
    try {
      final response = await _httpClient.get(uri).timeout(timeout);
      _cardLog.info(
        'HTTP GET $uri -> ${response.statusCode} em ${stopwatch.elapsed}',
      );
      return response;
    } on TimeoutException catch (error) {
      _cardLog.warning('Timeout HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    } on SocketException catch (error) {
      _cardLog.warning('Socket indisponível em HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    } on http.ClientException catch (error) {
      _cardLog.warning('Falha de cliente em HTTP GET $uri', error);
      throw CardUnreachableException(uri, error);
    }
  }

  Uri _endpoint(String path) => _baseUri.resolve(path);

  Uri _cardPathUri(String path) => _ezShare
      ? _ezFileUri('download', path, extra: 'folderFlag=0')
      : _baseUri.resolve(_encodePath(path));

  /// Arquivos e corpos que não são a foto: páginas HTML (erro/redirecionamento)
  /// e, para JPEG, bytes sem a assinatura FF D8.
  bool _acceptableBody(
    String path,
    String? contentType,
    Uint8List bytes, {
    required bool checkMagic,
  }) {
    if (contentType?.toLowerCase().contains('text/html') ?? false) return false;
    if (_isJpegPath(path)) {
      // O FlashAir sempre responde image/jpeg; o EZ Share usa octet-stream.
      if (!_ezShare && !_isImage(contentType)) return false;
      return !checkMagic || _isJpeg(bytes);
    }
    return true;
  }

  // ---- EZ Share (galeria HTML) ----

  static const String _ezGalleryQuery = 'vtype=0&devw=320&devh=356&folderFlag=0';
  static const int _ezMaxPages = 50;

  Future<bool> _ezPing() async {
    final uri = Uri.parse('${_endpoint('/client')}?command=version');
    final response = await _get(uri, _requestTimeout);
    // O cartão manda "Content-Type: text/html;", que o pacote http não
    // consegue interpretar em response.body: lê os bytes diretamente.
    return response.statusCode == HttpStatus.ok &&
        latin1.decode(response.bodyBytes, allowInvalid: true).contains('<version>');
  }

  Future<List<CardItem>> _ezListDir(String path) async {
    final normalized = path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    if (normalized == '/' || normalized.isEmpty) {
      return const <CardItem>[
        CardItem(name: 'DCIM', parentPath: '/', size: 0, isDir: true),
      ];
    }
    if (normalized == '/DCIM') {
      final photos = await _ezGalleryPage(null, ftype: 0, page: 1);
      final videos = await _ezGalleryPage(null, ftype: 1, page: 1);
      final names = <String>{
        ...parseEzShareFolders(photos),
        ...parseEzShareFolders(videos),
      }.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return <CardItem>[
        for (final name in names)
          CardItem(name: name, parentPath: '/DCIM', size: 0, isDir: true),
      ];
    }
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length != 2 || segments.first != 'DCIM') {
      return const <CardItem>[];
    }
    final folder = segments[1];
    final items = <CardItem>[
      ...await _ezGalleryFiles(folder, normalized, ftype: 0),
      ...await _ezGalleryFiles(folder, normalized, ftype: 1),
    ];
    final unique = <String, CardItem>{for (final item in items) item.name: item};
    return unique.values.toList()
      ..sort((first, second) {
        final comparison = first.name.toLowerCase().compareTo(
          second.name.toLowerCase(),
        );
        return comparison != 0 ? comparison : first.name.compareTo(second.name);
      });
  }

  Future<List<CardItem>> _ezGalleryFiles(
    String folder,
    String parentPath, {
    required int ftype,
  }) async {
    final first = await _ezGalleryPage(folder, ftype: ftype, page: 1);
    final items = parseEzShareGallery(first, parentPath);
    final pages = parseEzShareAllPage(first);
    final seen = items.map((item) => item.name).toSet();
    for (var page = 2; page <= pages && page <= _ezMaxPages; page++) {
      final html = await _ezGalleryPage(folder, ftype: ftype, page: page);
      final pageItems = parseEzShareGallery(html, parentPath)
          .where((item) => seen.add(item.name))
          .toList();
      if (pageItems.isEmpty) {
        _cardLog.warning(
          'Página $page da pasta $folder não trouxe arquivos novos; '
          'paginação do EZ Share interrompida.',
        );
        break;
      }
      items.addAll(pageItems);
    }
    return items;
  }

  Future<String> _ezGalleryPage(
    String? folder, {
    required int ftype,
    required int page,
  }) async {
    final query = StringBuffer('$_ezGalleryQuery&ftype=$ftype')
      ..write(folder == null ? '' : '&fdir=${Uri.encodeQueryComponent(folder)}')
      ..write(page > 1 ? '&pid=$page' : '');
    final uri = Uri.parse('${_endpoint('/photo')}?$query');
    final response = await _get(uri, _requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      throw CardHttpException(response.statusCode, uri);
    }
    final body = latin1.decode(response.bodyBytes, allowInvalid: true);
    if (isEzShareRedirectPage(body)) {
      throw const CardParseException(
        'O cartão respondeu com a página de boas-vindas em vez da galeria.',
      );
    }
    return body;
  }

  /// URL de um arquivo /DCIM/<pasta>/<nome> nos endpoints do EZ Share.
  Uri _ezFileUri(String endpoint, String path, {String extra = ''}) {
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length < 2) {
      throw CardParseException('Caminho inválido para o EZ Share: $path');
    }
    final name = segments.last;
    final folder = segments[segments.length - 2];
    final query =
        'fname=${Uri.encodeQueryComponent(name)}'
        '&fdir=${Uri.encodeQueryComponent(folder)}'
        '${extra.isEmpty ? '' : '&$extra'}';
    return Uri.parse('${_endpoint('/$endpoint')}?$query');
  }

  bool _ezIsVideo(String path) => CardItem(
    name: path.split('/').last,
    parentPath: '/',
    size: 0,
    isDir: false,
  ).isVideo;
}

bool _isJpegPath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.jpg') || lower.endsWith('.jpeg');
}

typedef CancelToken = CancellationToken;

class CancellationToken {
  bool get isCancelled => _isCancelled;

  bool _isCancelled = false;
  final Set<void Function()> _listeners = <void Function()>{};

  void cancel() {
    if (_isCancelled) {
      return;
    }
    _isCancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }

  void _addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void _removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

class HeadResult {
  const HeadResult({required this.bytes, required this.totalSize});
  final Uint8List bytes;
  final int? totalSize;
}

class ThumbResult {
  const ThumbResult({
    required this.bytes,
    this.width,
    this.height,
    this.orientation,
  });
  final Uint8List bytes;
  final int? width;
  final int? height;
  final int? orientation;
}

sealed class CardException implements Exception {
  const CardException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

class CardUnreachableException extends CardException {
  CardUnreachableException(this.uri, this.cause)
    : super('Não foi possível acessar o cartão em $uri.');

  final Uri uri;
  final Object cause;
}

class CardParseException extends CardException {
  const CardParseException(super.message);
}

class CardHttpException extends CardException {
  CardHttpException(this.statusCode, this.uri)
    : super('O cartão respondeu com HTTP $statusCode em $uri.');

  final int statusCode;
  final Uri uri;
}

class CardFileNotFoundException extends CardException {
  CardFileNotFoundException(this.uri)
    : super('O arquivo não existe mais no cartão.');
  final Uri uri;
}

class CardFileChangedException extends CardException {
  CardFileChangedException(this.expectedSize, this.actualSize)
    : super('O arquivo mudou desde a última listagem.');
  final int expectedSize;
  final int actualSize;
}

class CardRangeUnsupportedException extends CardException {
  const CardRangeUnsupportedException()
    : super('O cartão não oferece download parcial nesta sessão.');
}

class CardRequestCancelledException extends CardException {
  const CardRequestCancelledException() : super('A solicitação foi cancelada.');
}

class CardDeleteException extends CardException {
  CardDeleteException({required this.statusCode, required this.body})
    : super(
        statusCode == null
            ? body
            : 'Falha ao excluir o arquivo: HTTP $statusCode, resposta "$body".',
      );

  final int? statusCode;
  final String body;
}

class CardUnsupportedException extends CardException {
  const CardUnsupportedException(this.operation)
    : super('Este cartão não permite $operation pelo Wi-Fi.');
  final String operation;
}

class FolderNotEmptyException extends CardException {
  FolderNotEmptyException(this.path, this.count)
    : super('A pasta "$path" não está vazia ($count itens).');

  final String path;
  final int count;
}

enum _RequestPriority { high, normal, low }

class _RequestQueue {
  _RequestQueue(this.maxConcurrent) {
    if (maxConcurrent < 1) {
      throw ArgumentError.value(
        maxConcurrent,
        'maxConcurrent',
        'Deve ser maior que zero.',
      );
    }
  }

  int maxConcurrent;
  final List<_QueuedRequest> _pending = <_QueuedRequest>[];
  int _inFlight = 0;

  Future<T> schedule<T>(
    Future<T> Function() operation, {
    required _RequestPriority priority,
    CancellationToken? cancellationToken,
    T Function()? onCancelled,
  }) {
    if (cancellationToken?.isCancelled ?? false) {
      return Future<T>.value(onCancelled!());
    }

    final completer = Completer<T>();
    late final _QueuedRequest request;

    void cancelPending() {
      if (request.started || !_pending.remove(request)) {
        return;
      }
      cancellationToken?._removeListener(cancelPending);
      completer.complete(onCancelled!());
    }

    request = _QueuedRequest(
      priority: priority,
      start: () {
        request.started = true;
        cancellationToken?._removeListener(cancelPending);
        _inFlight++;
        _run(operation, completer);
      },
    );
    _pending.add(request);
    cancellationToken?._addListener(cancelPending);
    _drain();
    return completer.future;
  }

  Future<void> _run<T>(
    Future<T> Function() operation,
    Completer<T> completer,
  ) async {
    try {
      completer.complete(await operation());
    } catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    } finally {
      _inFlight--;
      _drain();
    }
  }

  void _drain() {
    while (_inFlight < maxConcurrent && _pending.isNotEmpty) {
      var nextIndex = 0;
      for (var index = 1; index < _pending.length; index++) {
        if (_pending[index].priority.index <
            _pending[nextIndex].priority.index) {
          nextIndex = index;
        }
      }
      _pending.removeAt(nextIndex).start();
    }
  }
}

class _QueuedRequest {
  _QueuedRequest({required this.priority, required this.start});

  final _RequestPriority priority;
  final void Function() start;
  bool started = false;
}

void _validateDeletePath(String path) {
  final segments = path.split('/').where((segment) => segment.isNotEmpty);
  if (segments.length < 2) {
    throw CardDeleteException(
      statusCode: null,
      body: 'O caminho deve identificar um arquivo dentro de uma pasta.',
    );
  }
}

void _validateFolderDeletePath(String path) {
  final segments = path
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  if (segments.length < 2) {
    throw ArgumentError.value(
      path,
      'path',
      'Não é permitido apagar a raiz nem a pasta /DCIM.',
    );
  }
}

DateTime? _decodeFatDateTime(int date, int time) {
  final year = (date >> 9) + 1980;
  final month = (date >> 5) & 15;
  final day = date & 31;
  if (month == 0 || day == 0 || month > 12) {
    return null;
  }

  final hour = time >> 11;
  final minute = (time >> 5) & 63;
  final second = (time & 31) * 2;
  if (hour > 23 || minute > 59 || second > 59) {
    return null;
  }

  final result = DateTime(year, month, day, hour, minute, second);
  if (result.year != year ||
      result.month != month ||
      result.day != day ||
      result.hour != hour ||
      result.minute != minute ||
      result.second != second) {
    return null;
  }
  return result;
}

Future<Uint8List> _readDownload(
  http.StreamedResponse response,
  DownloadProgress? onProgress,
) async {
  final bytes = BytesBuilder(copy: false);
  var receivedBytes = 0;
  await for (final chunk in response.stream) {
    bytes.add(chunk);
    receivedBytes += chunk.length;
    onProgress?.call(receivedBytes, response.contentLength);
  }
  return bytes.takeBytes();
}

Future<Uint8List> _readLimited(
  Stream<List<int>> stream,
  int limit,
  CancellationToken? cancellationToken,
) {
  final completer = Completer<Uint8List>();
  final bytes = BytesBuilder(copy: false);
  late final StreamSubscription<List<int>> subscription;
  late final void Function() cancelListener;
  var completed = false;

  Future<void> finish() async {
    if (completed) return;
    completed = true;
    cancellationToken?._removeListener(cancelListener);
    await subscription.cancel();
    completer.complete(bytes.takeBytes());
  }

  Future<void> cancel() async {
    if (completed) return;
    completed = true;
    cancellationToken?._removeListener(cancelListener);
    await subscription.cancel();
    completer.completeError(const CardRequestCancelledException());
  }

  subscription = stream.listen(
    (chunk) {
      if (completed) return;
      final remaining = limit - bytes.length;
      if (remaining > 0) {
        bytes.add(
          chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
        );
      }
      if (bytes.length >= limit) unawaited(finish());
    },
    onError: (Object error, StackTrace stack) {
      if (completed) return;
      completed = true;
      cancellationToken?._removeListener(cancelListener);
      completer.completeError(error, stack);
    },
    onDone: () {
      if (completed) return;
      completed = true;
      cancellationToken?._removeListener(cancelListener);
      completer.complete(bytes.takeBytes());
    },
    cancelOnError: true,
  );
  cancelListener = () => unawaited(cancel());
  cancellationToken?._addListener(cancelListener);
  return completer.future;
}

({int start, int end, int total})? _parseContentRange(String? value) {
  if (value == null) return null;
  final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(value.trim());
  if (match == null) return null;
  final start = int.parse(match[1]!);
  final end = int.parse(match[2]!);
  final total = int.parse(match[3]!);
  if (end < start || total <= end) return null;
  return (start: start, end: end, total: total);
}

bool _isRedirect(int statusCode) => statusCode >= 300 && statusCode < 400;

bool _isImage(String? contentType) =>
    contentType?.toLowerCase().startsWith('image/') ?? false;

bool _isJpeg(List<int> bytes) =>
    bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;

int? _positiveInt(String? value) {
  final number = int.tryParse(value ?? '');
  return number != null && number > 0 ? number : null;
}

int? _orientation(String? value) {
  final number = int.tryParse(value ?? '');
  return number != null && number >= 1 && number <= 8 ? number : null;
}

String _encodePath(String path) {
  final segments = path
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .map(Uri.encodeComponent)
      .join('/');
  return '/$segments';
}
