import 'dart:io';

import 'package:open_sd_viewer_updater/updater.dart';

Future<void> main(List<String> arguments) async {
  final code = await runUpdater(arguments);
  exitCode = code;
}
