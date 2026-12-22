import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class IosGuidePlatformInfo {
  const IosGuidePlatformInfo({
    required this.isIos,
    required this.shortcutsInstalled,
    this.bundleId = '',
  });

  final bool isIos;
  final bool shortcutsInstalled;
  final String bundleId;

  /// 内置预制 iCloud 快捷指令绑定的是主构建包名 `com.snapledger.snapLedger`。
  /// 若当前运行在 SideStore 自签或其他自定义包名下，该链接会因包名不同报「未知操作」，应走 2 步极简自建或 URL Scheme。
  bool get matchesBundledShortcutBundleId =>
      !isIos || bundleId.isEmpty || bundleId == 'com.snapledger.snapLedger';
}

class PickedCsvFile {
  const PickedCsvFile({
    required this.fileName,
    required this.content,
  });

  final String fileName;
  final String content;
}

class AssistantAttachment {
  const AssistantAttachment({
    required this.id,
    required this.fileName,
    required this.mimeType,
    this.textContent = '',
    this.base64Image,
    this.sizeBytes = 0,
  });

  final String id;
  final String fileName;
  final String mimeType;
  final String textContent;
  final String? base64Image;
  final int sizeBytes;

  bool get isImage => mimeType.startsWith('image/');

  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    if (sizeBytes < 1024) return '${sizeBytes}B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)}KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }

  /// 持久化到会话历史时跳过大体积 Base64 图片并截断长正文，保证本地 JSON 轻量秒读。
  Map<String, dynamic> toStorageJson() => {
        'id': id,
        'fileName': fileName,
        'mimeType': mimeType,
        'textContent': textContent.length > 2000
            ? '${textContent.substring(0, 2000)}…'
            : textContent,
        'sizeBytes': sizeBytes,
      };

  factory AssistantAttachment.fromStorageJson(Map<String, dynamic> json) {
    return AssistantAttachment(
      id: (json['id'] as String?) ?? '',
      fileName: (json['fileName'] as String?) ?? '附件',
      mimeType: (json['mimeType'] as String?) ?? 'text/plain',
      textContent: (json['textContent'] as String?) ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class AssistantFilePickResult {
  const AssistantFilePickResult({
    this.attachments = const [],
    this.skippedNotes = const [],
  });

  final List<AssistantAttachment> attachments;
  final List<String> skippedNotes;
}

class IosGuideLaunchResult {
  const IosGuideLaunchResult({
    required this.launched,
    required this.isIos,
    required this.message,
  });

  final bool launched;
  final bool isIos;
  final String message;
}

/// Flutter <-> iOS 原生自动引导通道：
/// - 一键拉起「快捷指令」新建指令页 / 自动化页 / 试运行指定指令
/// - 一键打开系统「设置」（引导进入「无障碍 → 触控 → 轻点背面」）
/// - 主动刷新 AppShortcuts 参数索引，让 iOS 立刻识别最新自定义用途
class IosGuideBridge {
  static const MethodChannel _channel =
      MethodChannel('com.mrhai.snapledger/ios_guide');

  static bool get _isNativeIos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<IosGuidePlatformInfo> getPlatformInfo() async {
    if (!_isNativeIos) {
      return const IosGuidePlatformInfo(
        isIos: false,
        shortcutsInstalled: false,
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getPlatformInfo',
      );
      return IosGuidePlatformInfo(
        isIos: raw?['isIos'] == true,
        shortcutsInstalled: raw?['shortcutsInstalled'] == true,
        bundleId: (raw?['bundleId'] as String?) ?? '',
      );
    } catch (_) {
      return const IosGuidePlatformInfo(
        isIos: true,
        shortcutsInstalled: true,
      );
    }
  }

  static Future<bool> refreshShortcuts() async {
    if (!_isNativeIos) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('refreshShortcuts');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 通知 iOS 原生层重建账本快照并刷新桌面/锁屏小组件与 Apple Watch。
  static Future<bool> refreshWidgetsAndWatch() async {
    if (!_isNativeIos) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('refreshWidgetsAndWatch');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<IosGuideLaunchResult> openShortcutsCreate() async {
    if (!_isNativeIos) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；装到 iPhone 后点此将直接拉起「快捷指令」新建页面。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>('openShortcutsCreate');
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已复制名称并打开空白「新建快捷指令」页，按步骤添加「截屏」和「截屏识别记账」2 个动作即可。'
            : '未能打开「快捷指令」，请确认未卸载系统自带的「快捷指令」App。',
      );
    } catch (_) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '请手动打开 iPhone「快捷指令」App 并点击右上角「+」。',
      );
    }
  }

  static Future<IosGuideLaunchResult> openShortcutsAutomation() async {
    if (!_isNativeIos) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；装到 iPhone 后点此将直接打开「快捷指令 → 新建自动化」。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>('openShortcutsAutomation');
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已打开「快捷指令 · 自动化」，请点右上角「+」→ 选「信息」→「信息包含」填「元」→ 勾「立即运行」。'
            : '未能打开「快捷指令」，请检查系统「快捷指令」App 是否可用。',
      );
    } catch (_) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '请手动打开 iPhone「快捷指令 → 自动化 → +」。',
      );
    }
  }

  static Future<IosGuideLaunchResult> openShortcutsApp() async {
    if (!_isNativeIos) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；装到 iPhone 后点此将直接打开「快捷指令」设置自动化。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>('openShortcutsApp');
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已打开「快捷指令」，请切到底部「自动化」标签新建通知触发器。'
            : '未能打开「快捷指令」，请检查系统「快捷指令」App 是否可用。',
      );
    } catch (_) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '请手动打开 iPhone「快捷指令 → 自动化」。',
      );
    }
  }

  static Future<IosGuideLaunchResult> runShortcut(String name) async {
    if (!_isNativeIos) {
      return IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；在 iPhone 上点此可直接试运行「$name」。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        'runShortcut',
        {'name': name},
      );
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已发起试运行「$name」，请观察顶部是否弹出消费用途选择框。'
            : '未找到名为「$name」的快捷指令，请确认名称完全一致。',
      );
    } catch (_) {
      return IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '请先在快捷指令中将名称保存为「$name」。',
      );
    }
  }

  static Future<IosGuideLaunchResult> openBackTapSettings() async {
    if (!_isNativeIos) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；在 iPhone 上点此将打开「设置」（进入「无障碍 → 触控 → 轻点背面 → 轻点三下」）。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>('openBackTapSettings');
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已打开 iPhone「设置」。若停在本 App 权限页请点左上角返回，再进入「无障碍（旧版叫辅助功能）→ 触控 → 轻点背面 → 轻点三下」勾选「海先生截屏记账」。'
            : '请手动打开 iPhone「设置 → 无障碍 → 触控 → 轻点背面 → 轻点三下」。',
      );
    } catch (_) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '请手动打开 iPhone「设置 → 无障碍 → 触控 → 轻点背面 → 轻点三下」。',
      );
    }
  }

  static Future<PickedCsvFile?> pickBillCsvFile() async {
    if (!_isNativeIos) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickBillCsvFile',
      );
      if (raw == null) return null;
      final content = (raw['content'] as String?) ?? '';
      if (content.trim().isEmpty) return null;
      return PickedCsvFile(
        fileName: (raw['fileName'] as String?) ?? '账单.csv',
        content: content,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>?> pickBillScreenshotsAndOcr() async {
    if (!_isNativeIos) return null;
    try {
      final raw = await _channel.invokeListMethod<String>(
        'pickBillScreenshotsAndOcr',
      );
      return raw;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> consumePendingQuickAction() async {
    if (!_isNativeIos) return null;
    try {
      return await _channel.invokeMethod<String>('consumePendingQuickAction');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> consumePendingDeepLinkText() async {
    if (!_isNativeIos) return null;
    try {
      return await _channel.invokeMethod<String>('consumePendingDeepLinkText');
    } catch (_) {
      return null;
    }
  }

  static void registerQuickActionHandler(
    void Function(String action) onAction, {
    void Function(String text)? onDeepLinkText,
    VoidCallback? onExternalLedgerChanged,
  }) {
    if (!_isNativeIos) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onQuickAction' && call.arguments is String) {
        onAction(call.arguments as String);
        return true;
      } else if (call.method == 'onDeepLinkText' &&
          call.arguments is String &&
          onDeepLinkText != null) {
        onDeepLinkText(call.arguments as String);
        return true;
      } else if (call.method == 'onExternalLedgerChanged' &&
          onExternalLedgerChanged != null) {
        onExternalLedgerChanged();
        return true;
      }
      return false;
    });
  }

  static Future<IosGuideLaunchResult> openExternalUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '请先填入有效的 iCloud 快捷指令链接',
      );
    }
    if (!_isNativeIos) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: false,
        message: '当前为非 iPhone 环境；在 iPhone 上打开 iCloud 快捷指令链接将直接弹出系统「添加快捷指令」窗口。',
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openExternalUrl',
        {'url': trimmed},
      );
      return IosGuideLaunchResult(
        launched: ok == true,
        isIos: true,
        message: ok == true
            ? '已调起系统快捷指令导入页，点击蓝色「添加快捷指令」即 1 秒完成！'
            : '链接无法打开，请确认是以 https://www.icloud.com/shortcuts/ 开头。',
      );
    } catch (_) {
      return const IosGuideLaunchResult(
        launched: false,
        isIos: true,
        message: '无法打开该链接，请复制到 Safari 中打开导入。',
      );
    }
  }

  /// 将敏感配置（WebDAV / AI 凭据）双写到 iOS Keychain，SideStore 重装或重建沙盒容器时自动恢复防丢。
  static Future<bool> saveSecureConfigBackup(String key, String value) async {
    if (!_isNativeIos || key.trim().isEmpty || value.trim().isEmpty) {
      return false;
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        'saveSecureConfigBackup',
        {'key': key, 'value': value},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 打开 iOS 原生文件选择器，支持 Excel (.xlsx/.xls)、Word (.docx/.doc/.rtf)、PPT (.pptx)、
  /// Markdown (.md)、PDF（含扫描 OCR）、CSV/TSV、TXT/JSON/HTML/XML、ZIP 与图片多文件提取。
  static Future<AssistantFilePickResult?> pickAssistantFiles() async {
    if (!_isNativeIos) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('pickAssistantFiles');
      if (raw == null) return null;

      List<dynamic> rawItems = const [];
      final skippedNotes = <String>[];
      if (raw is Map) {
        if (raw['attachments'] is List) {
          rawItems = raw['attachments'] as List<dynamic>;
        }
        if (raw['skippedNotes'] is List) {
          for (final n in raw['skippedNotes'] as List<dynamic>) {
            final s = n?.toString().trim() ?? '';
            if (s.isNotEmpty) skippedNotes.add(s);
          }
        }
      } else if (raw is List) {
        rawItems = raw;
      }

      final stamp = DateTime.now().microsecondsSinceEpoch;
      final list = <AssistantAttachment>[];
      for (var i = 0; i < rawItems.length; i++) {
        final item = rawItems[i];
        if (item is! Map) continue;
        final name = (item['fileName'] as String?)?.trim() ?? '附件_${i + 1}.txt';
        final mime = (item['mimeType'] as String?)?.trim() ?? 'text/plain';
        final text = (item['textContent'] as String?) ?? '';
        final b64 = (item['base64Data'] as String?)?.trim();
        final size = (item['sizeBytes'] as num?)?.toInt() ?? text.length;
        if (text.trim().isEmpty && (b64 == null || b64.isEmpty)) continue;
        list.add(
          AssistantAttachment(
            id: 'file_${stamp}_$i',
            fileName: name,
            mimeType: mime,
            textContent: text,
            base64Image: b64,
            sizeBytes: size,
          ),
        );
      }
      return AssistantFilePickResult(
        attachments: list,
        skippedNotes: skippedNotes,
      );
    } catch (_) {
      return null;
    }
  }

  /// 打开 iOS 原生相册选择器（最多 6 张），同时返回压缩后的 Base64 原图与离线 Vision OCR 文本。
  static Future<List<AssistantAttachment>?> pickAssistantImages() async {
    if (!_isNativeIos) return null;
    try {
      final raw = await _channel.invokeListMethod<dynamic>('pickAssistantImages');
      if (raw == null) return null;
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final list = <AssistantAttachment>[];
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        if (item is! Map) continue;
        final name = (item['fileName'] as String?)?.trim() ?? '账单截图_${i + 1}.jpg';
        final mime = (item['mimeType'] as String?)?.trim() ?? 'image/jpeg';
        final b64 = (item['base64Data'] as String?)?.trim();
        final ocr = (item['ocrText'] as String?) ?? '';
        final size = (item['sizeBytes'] as num?)?.toInt() ?? 0;
        if ((b64 == null || b64.isEmpty) && ocr.trim().isEmpty) continue;
        list.add(
          AssistantAttachment(
            id: 'img_${stamp}_$i',
            fileName: name,
            mimeType: mime,
            textContent: ocr,
            base64Image: b64,
            sizeBytes: size,
          ),
        );
      }
      return list;
    } catch (_) {
      return null;
    }
  }

  /// 从 iOS Keychain 读取配置备份；非 iOS 或测试环境返回 null。
  static Future<String?> readSecureConfigBackup(String key) async {
    if (!_isNativeIos || key.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<String>(
        'readSecureConfigBackup',
        {'key': key},
      );
      if (raw == null || raw.trim().isEmpty) return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  /// 读取 iOS 原生运行时摘要（App 版本、Build、系统版本、当前物理内存占用 MB）。
  static Future<Map<String, String>> getRuntimeDiagnostics() async {
    if (!_isNativeIos) return const {};
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getRuntimeDiagnostics',
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.value != null && entry.value.toString().trim().isNotEmpty)
            entry.key: entry.value.toString().trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// 通过 iOS 原生通道追加诊断日志（附带真实 Mach `phys_footprint` 内存读数并立刻 fsync 落盘）。
  static Future<bool> appendNativeDiagnosticLog({
    required String runId,
    required String source,
    required String level,
    required String stage,
    required String message,
    int? elapsedMs,
    Map<String, String> meta = const {},
  }) async {
    if (!_isNativeIos) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('appendDiagnosticLog', {
        'runId': runId,
        'source': source,
        'level': level,
        'stage': stage,
        'message': message,
        'elapsedMs': ?elapsedMs,
        if (meta.isNotEmpty) 'meta': meta,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 清空 iOS 原生诊断日志文件。
  static Future<bool> clearNativeDiagnosticLogs() async {
    if (!_isNativeIos) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('clearDiagnosticLogs');
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
