import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Nomes usados por versões anteriores do app, do mais recente ao mais antigo.
/// A pasta de configurações depende do nome (Linux: APPLICATION_ID; Windows:
/// CompanyName\ProductName), por isso cada troca de nome precisa entrar aqui.
const List<({String company, String product, String slug})> legacyAppNames =
    <({String company, String product, String slug})>[
      (
        company: 'br.com.diogosperandio',
        product: 'Toshiba FlashAir WiFi Viewer',
        slug: 'toshiba_flashair_wifi_viewer',
      ),
      (
        company: 'com.example',
        product: 'Toshiba FlashAir WiFi Viewer',
        slug: 'toshiba_flashair_wifi_viewer',
      ),
    ];

class PreferencesMigration {
  PreferencesMigration({
    this.oldSupportDirectory,
    this.newSupportDirectory,
    String? platform,
  }) : _platform = platform ?? Platform.operatingSystem;

  static const String preferencesFileName = 'shared_preferences.json';

  /// Quando informado, é a única origem considerada (usado nos testes).
  final Directory? oldSupportDirectory;
  final Directory? newSupportDirectory;
  final String _platform;
  final Logger _log = Logger('PreferencesMigration');

  Future<bool> migrateIfNeeded() async {
    final newDirectory =
        newSupportDirectory ?? await getApplicationSupportDirectory();
    final newPreferences = File(
      path.join(newDirectory.path, preferencesFileName),
    );
    if (await newPreferences.exists()) return false;

    final candidates = oldSupportDirectory != null
        ? <Directory>[oldSupportDirectory!]
        : legacySupportDirectories(newDirectory, _platform);
    for (final oldDirectory in candidates) {
      final oldPreferences = File(
        path.join(oldDirectory.path, preferencesFileName),
      );
      if (!await oldPreferences.exists()) continue;
      await newPreferences.parent.create(recursive: true);
      await oldPreferences.copy(newPreferences.path);
      _log.info(
        'Preferências importadas de ${oldPreferences.path} para '
        '${newPreferences.path}.',
      );
      return true;
    }
    return false;
  }
}

/// Pastas de configuração das versões anteriores, na ordem em que devem ser
/// procuradas. [current] é a pasta de suporte do nome atual.
List<Directory> legacySupportDirectories(Directory current, String platform) {
  if (platform == 'windows') {
    // %APPDATA%\<CompanyName>\<ProductName>
    final roaming = current.parent.parent;
    return <Directory>[
      for (final legacy in legacyAppNames)
        Directory(path.join(roaming.path, legacy.company, legacy.product)),
    ];
  }
  if (platform == 'linux') {
    // ~/.local/share/<APPLICATION_ID>
    final dataHome = current.parent;
    return <Directory>[
      for (final legacy in legacyAppNames)
        Directory(path.join(dataHome.path, '${legacy.company}.${legacy.slug}')),
    ];
  }
  return const <Directory>[];
}
