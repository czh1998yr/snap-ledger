import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'key_value_file_store.dart';

/// iOS / Windows 本地文件存储实现。
/// iOS 端固定读写 `<Documents>/snap_ledger/*.json`，与原生 Swift AppIntents 完全共享同一目录。
/// 所有同文件名的落盘均经过按文件串行队列 + 唯一临时文件原子替换，彻底杜绝并发复核/同步时的 `.tmp` 竞态崩溃。
class PlatformKeyValueStore implements KeyValueFileStore {
  const PlatformKeyValueStore({this.overrideDirectoryPath});

  /// 仅用于测试覆盖存储目录；生产环境为 null，使用系统 Documents/snap_ledger。
  final String? overrideDirectoryPath;

  static const String _folderName = 'snap_ledger';
  static final Map<String, Future<void>> _writeQueues = <String, Future<void>>{};
  static int _tempSeq = 0;

  Future<Directory> _ensureStorageDir() async {
    final targetDir = overrideDirectoryPath != null
        ? Directory(overrideDirectoryPath!)
        : Directory(
            '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}$_folderName',
          );
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    return targetDir;
  }

  String _lockKey(String fileName) =>
      '${overrideDirectoryPath ?? '__default_docs__'}|$fileName';

  @override
  Future<String?> readFile(String fileName) async {
    final inflight = _writeQueues[_lockKey(fileName)];
    if (inflight != null) {
      await inflight;
    }
    final dir = await _ensureStorageDir();
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> writeFile(String fileName, String content) async {
    // 必须在首个 await 之前同步入队，严格保证调用顺序（FIFO），防止旧快照反超新快照落盘
    final key = _lockKey(fileName);
    final prev = _writeQueues[key] ?? Future<void>.value();
    final completer = Completer<void>();
    _writeQueues[key] = completer.future;

    try {
      await prev;
      final dir = await _ensureStorageDir();
      final target = File('${dir.path}${Platform.pathSeparator}$fileName');
      final seq = ++_tempSeq;
      final temp = File(
        '${dir.path}${Platform.pathSeparator}.$fileName.${DateTime.now().microsecondsSinceEpoch}.$seq.tmp',
      );
      try {
        await temp.writeAsString(content, flush: true);
        if (Platform.isWindows) {
          try {
            await temp.rename(target.path);
          } on FileSystemException {
            if (await target.exists()) {
              await target.delete();
            }
            await temp.rename(target.path);
          }
        } else {
          // POSIX（iOS / macOS / Linux）下 rename 为原生原子替换，无需先 delete 避免断电空窗
          await temp.rename(target.path);
        }
      } catch (_) {
        try {
          if (await temp.exists()) {
            await temp.delete();
          }
        } catch (_) {}
        rethrow;
      }
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_writeQueues[key], completer.future)) {
        _writeQueues.remove(key);
      }
    }
  }

  @override
  Future<String> describeStorageLocation() async {
    final dir = await _ensureStorageDir();
    return dir.path;
  }
}
