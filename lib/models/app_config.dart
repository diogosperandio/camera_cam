class AppConfig {
  const AppConfig({
    this.cardType = CardType.flashAir,
    this.ssid,
    this.baseUrl = 'http://flashair',
    this.outputDir,
    this.disconnectOnClose = true,
    this.deleteEnabled = false,
    this.sortBy = SortBy.name,
    this.snackBarSeconds = 15,
    this.rotateSaveMode = 'exif',
    this.autoCheckUpdates = true,
    this.showInfoPanel = false,
    this.lastUpdateCheck,
    this.skippedVersion,
  });

  static const Object _notProvided = Object();

  final CardType cardType;
  final String? ssid;
  final String baseUrl;
  final String? outputDir;
  final bool disconnectOnClose;
  final bool deleteEnabled;
  final SortBy sortBy;
  final int snackBarSeconds;
  final String rotateSaveMode;
  final bool autoCheckUpdates;
  final bool showInfoPanel;
  final DateTime? lastUpdateCheck;
  final String? skippedVersion;

  AppConfig copyWith({
    CardType? cardType,
    Object? ssid = _notProvided,
    String? baseUrl,
    Object? outputDir = _notProvided,
    bool? disconnectOnClose,
    bool? deleteEnabled,
    SortBy? sortBy,
    int? snackBarSeconds,
    String? rotateSaveMode,
    bool? autoCheckUpdates,
    bool? showInfoPanel,
    Object? lastUpdateCheck = _notProvided,
    Object? skippedVersion = _notProvided,
  }) {
    return AppConfig(
      cardType: cardType ?? this.cardType,
      ssid: identical(ssid, _notProvided) ? this.ssid : ssid as String?,
      baseUrl: baseUrl ?? this.baseUrl,
      outputDir: identical(outputDir, _notProvided)
          ? this.outputDir
          : outputDir as String?,
      disconnectOnClose: disconnectOnClose ?? this.disconnectOnClose,
      deleteEnabled: deleteEnabled ?? this.deleteEnabled,
      sortBy: sortBy ?? this.sortBy,
      snackBarSeconds: snackBarSeconds ?? this.snackBarSeconds,
      rotateSaveMode: _validRotateSaveMode(
        rotateSaveMode ?? this.rotateSaveMode,
      ),
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      showInfoPanel: showInfoPanel ?? this.showInfoPanel,
      lastUpdateCheck: identical(lastUpdateCheck, _notProvided)
          ? this.lastUpdateCheck
          : lastUpdateCheck as DateTime?,
      skippedVersion: identical(skippedVersion, _notProvided)
          ? this.skippedVersion
          : skippedVersion as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'cardType': cardType.name,
      'ssid': ssid,
      'baseUrl': baseUrl,
      'outputDir': outputDir,
      'disconnectOnClose': disconnectOnClose,
      'deleteEnabled': deleteEnabled,
      'sortBy': sortBy.name,
      'snackBarSeconds': snackBarSeconds,
      'rotateSaveMode': rotateSaveMode,
      'autoCheckUpdates': autoCheckUpdates,
      'showInfoPanel': showInfoPanel,
      'lastUpdateCheck': lastUpdateCheck?.toIso8601String(),
      'skippedVersion': skippedVersion,
    };
  }

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    return AppConfig(
      cardType: CardType.values.firstWhere(
        (value) => value.name == json['cardType'],
        orElse: () => CardType.flashAir,
      ),
      ssid: json['ssid'] as String?,
      baseUrl: json['baseUrl'] as String? ?? 'http://flashair',
      outputDir: json['outputDir'] as String?,
      disconnectOnClose: json['disconnectOnClose'] as bool? ?? true,
      deleteEnabled: json['deleteEnabled'] as bool? ?? false,
      sortBy: SortBy.values.firstWhere(
        (value) => value.name == json['sortBy'],
        orElse: () => SortBy.name,
      ),
      snackBarSeconds: _clampSnackBarSeconds(json['snackBarSeconds']),
      rotateSaveMode: _validRotateSaveMode(json['rotateSaveMode']),
      autoCheckUpdates: json['autoCheckUpdates'] as bool? ?? true,
      showInfoPanel: json['showInfoPanel'] as bool? ?? false,
      lastUpdateCheck: _parseDate(json['lastUpdateCheck']),
      skippedVersion: json['skippedVersion'] as String?,
    );
  }
}

DateTime? _parseDate(Object? value) {
  return value is String ? DateTime.tryParse(value) : null;
}

String _validRotateSaveMode(Object? value) {
  return value == 'pixels' ? 'pixels' : 'exif';
}

int _clampSnackBarSeconds(Object? value) {
  final seconds = value is num ? value.toInt() : 15;
  return seconds.clamp(3, 60);
}

enum SortBy { name, date, size }

/// Tipos de cartão Wi-Fi, com a rede e o endereço de fábrica de cada um.
enum CardType {
  flashAir(
    label: 'Toshiba FlashAir',
    defaultSsid: 'flashair',
    defaultBaseUrl: 'http://flashair',
    supported: true,
  ),
  // O app ainda não lê este cartão: a listagem pela galeria entra na Etapa 20.
  ezShare(
    label: 'EZ Share',
    defaultSsid: 'ez Share',
    defaultBaseUrl: 'http://192.168.4.1',
    supported: false,
  );

  const CardType({
    required this.label,
    required this.defaultSsid,
    required this.defaultBaseUrl,
    required this.supported,
  });

  final String label;
  final String defaultSsid;
  final String defaultBaseUrl;
  final bool supported;
}
