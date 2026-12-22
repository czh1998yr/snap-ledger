/// 跨平台键值文件存储抽象（iOS/Windows 写入共享 Documents/snap_ledger，Web 写入 LocalStorage，测试可用内存实现）。
abstract interface class KeyValueFileStore {
  Future<String?> readFile(String fileName);
  Future<void> writeFile(String fileName, String content);
  Future<String> describeStorageLocation();
}

class InMemoryKeyValueStore implements KeyValueFileStore {
  final Map<String, String> _files = {};

  @override
  Future<String?> readFile(String fileName) async => _files[fileName];

  @override
  Future<void> writeFile(String fileName, String content) async {
    _files[fileName] = content;
  }

  @override
  Future<String> describeStorageLocation() async => '内存测试存储';
}
