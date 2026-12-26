import 'dart:io';

import 'package:flutter/material.dart';

/// 只枚举选定文件夹第一层，选择后仍由迁移面板单独确认导入。
class BackupPicker extends StatefulWidget {
  const BackupPicker({super.key, required this.initialDirectory});
  final Future<Directory> Function() initialDirectory;

  @override
  State<BackupPicker> createState() => _BackupPickerState();
}

class _BackupPickerState extends State<BackupPicker> {
  final _path = TextEditingController();
  late Future<List<File>> _files;

  @override
  void initState() {
    super.initState();
    _files = widget.initialDirectory().then(_list);
  }

  Future<List<File>> _list(Directory directory) async {
    final files = await directory
        .list(followLinks: false)
        .where(
          (entry) => entry is File && entry.path.toLowerCase().endsWith('.dat'),
        )
        .cast<File>()
        .toList();
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  String? _error;
  Future<void> _open() async {
    final path = _path.text.trim();
    if (path.isEmpty) return;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (!mounted || path != _path.text.trim()) return;
    if (type == FileSystemEntityType.directory) {
      setState(() {
        _error = null;
        _files = _list(Directory(path));
      });
    } else if (type == FileSystemEntityType.file &&
        path.toLowerCase().endsWith('.dat')) {
      Navigator.pop(context, path);
    } else {
      setState(() => _error = '请选择文件夹或 .dat 备份文件');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('选择备份文件'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _path,
            autofocus: true,
            key: const ValueKey('backup-path-field'),
            onSubmitted: (_) => _open(),
            decoration: InputDecoration(
              labelText: '文件夹或备份文件路径',
              hintText: '默认浏览文档文件夹',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SizedBox(
              height: 210,
              child: FutureBuilder<List<File>>(
                future: _files,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(child: Text('读取失败，请输入其他文件夹路径'));
                  }
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final files = snapshot.requireData;
                  if (files.isEmpty) {
                    return const Center(child: Text('此文件夹没有 .dat 备份文件'));
                  }
                  return ListView.builder(
                    itemCount: files.length,
                    itemBuilder: (context, index) {
                      final file = files[index];
                      return ListTile(
                        leading: const Icon(Icons.insert_drive_file_outlined),
                        title: Text(
                          file.uri.pathSegments.last,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(context, file.path),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('backup-path-confirm'),
        onPressed: _open,
        child: const Text('打开'),
      ),
    ],
  );
}
