import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'theme_mode_controller.dart';

class FileThemeModeStore implements ThemeModeStore {
  FileThemeModeStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;

  Future<File> _file() async => File(
    '${(await _directory()).path}${Platform.pathSeparator}theme-mode.txt',
  );

  @override
  Future<ThemeMode?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    return switch ((await file.readAsString()).trim()) {
      'system' => ThemeMode.system,
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => null,
    };
  }

  @override
  Future<void> write(ThemeMode mode) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final scratch = await file.parent.createTemp('theme-mode-');
    try {
      final pending = await File('${scratch.path}${Platform.pathSeparator}mode')
          .writeAsString(mode.name, flush: true);
      await pending.rename(file.path);
    } finally {
      await scratch.delete(recursive: true);
    }
  }
}
