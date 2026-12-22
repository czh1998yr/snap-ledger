import 'package:shared_preferences/shared_preferences.dart';

import 'key_value_file_store.dart';

/// Web 平台降级存储实现（iOS / Windows 使用本地文件与 Swift 共享沙盒目录）。
class PlatformKeyValueStore implements KeyValueFileStore {
  const PlatformKeyValueStore({this.overrideDirectoryPath});

  final String? overrideDirectoryPath;

  @override
  Future<String?> readFile(String fileName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('snap_ledger_$fileName');
  }

  @override
  Future<void> writeFile(String fileName, String content) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('snap_ledger_$fileName', content);
  }

  @override
  Future<String> describeStorageLocation() async {
    return '浏览器本地存储 (Web LocalStorage)';
  }
}
