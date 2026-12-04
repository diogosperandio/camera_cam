import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:open_sd_viewer/core/preferences_migration.dart';

void main() {
  late Directory root;
  late Directory oldDirectory;
  late Directory newDirectory;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('preferences_migration_');
    oldDirectory = Directory(path.join(root.path, 'old'));
    newDirectory = Directory(path.join(root.path, 'new'));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('copies preferences when only the old file exists', () async {
    final oldFile = File(
      path.join(oldDirectory.path, PreferencesMigration.preferencesFileName),
    );
    await oldFile.create(recursive: true);
    await oldFile.writeAsString('{"flutter.app_config":"old"}');
    final migration = PreferencesMigration(
      oldSupportDirectory: oldDirectory,
      newSupportDirectory: newDirectory,
    );

    expect(await migration.migrateIfNeeded(), isTrue);
    expect(
      await File(
        path.join(newDirectory.path, PreferencesMigration.preferencesFileName),
      ).readAsString(),
      '{"flutter.app_config":"old"}',
    );
    expect(await oldFile.exists(), isTrue);
  });

  test('linux: imports from the previous app name before com.example', () async {
    final dataHome = Directory(path.join(root.path, 'share'));
    final current = Directory(
      path.join(dataHome.path, 'br.com.diogosperandio.open_sd_viewer'),
    );
    final previous = File(
      path.join(
        dataHome.path,
        'br.com.diogosperandio.toshiba_flashair_wifi_viewer',
        PreferencesMigration.preferencesFileName,
      ),
    );
    final older = File(
      path.join(
        dataHome.path,
        'com.example.toshiba_flashair_wifi_viewer',
        PreferencesMigration.preferencesFileName,
      ),
    );
    await previous.create(recursive: true);
    await previous.writeAsString('previous');
    await older.create(recursive: true);
    await older.writeAsString('older');

    final migration = PreferencesMigration(
      newSupportDirectory: current,
      platform: 'linux',
    );

    expect(await migration.migrateIfNeeded(), isTrue);
    expect(
      await File(
        path.join(current.path, PreferencesMigration.preferencesFileName),
      ).readAsString(),
      'previous',
    );
  });

  test('windows: looks under CompanyName\\ProductName of older names', () {
    final current = Directory(
      path.join(root.path, 'Roaming', 'br.com.diogosperandio', 'OpenSD Viewer'),
    );

    final candidates = legacySupportDirectories(current, 'windows');

    expect(candidates.map((d) => d.path).toList(), <String>[
      path.join(
        root.path,
        'Roaming',
        'br.com.diogosperandio',
        'Toshiba FlashAir WiFi Viewer',
      ),
      path.join(
        root.path,
        'Roaming',
        'com.example',
        'Toshiba FlashAir WiFi Viewer',
      ),
    ]);
  });

  test('returns false when no previous preferences exist', () async {
    final migration = PreferencesMigration(
      newSupportDirectory: newDirectory,
      platform: 'linux',
    );

    expect(await migration.migrateIfNeeded(), isFalse);
  });

  test('does not touch either file when the new file already exists', () async {
    final oldFile = File(
      path.join(oldDirectory.path, PreferencesMigration.preferencesFileName),
    );
    final newFile = File(
      path.join(newDirectory.path, PreferencesMigration.preferencesFileName),
    );
    await oldFile.create(recursive: true);
    await oldFile.writeAsString('old');
    await newFile.create(recursive: true);
    await newFile.writeAsString('new');
    final migration = PreferencesMigration(
      oldSupportDirectory: oldDirectory,
      newSupportDirectory: newDirectory,
    );

    expect(await migration.migrateIfNeeded(), isFalse);
    expect(await newFile.readAsString(), 'new');
    expect(await oldFile.readAsString(), 'old');
  });
}
