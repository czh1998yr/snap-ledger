import 'dart:async';
import 'dart:ui';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'models/diagnostic_log.dart';
import 'models/ledger_models.dart';
import 'services/ios_guide_bridge.dart';
import 'services/ledger_repository.dart';
import 'state/ledger_controller.dart';
import 'ui/add_edit_sheet.dart';
import 'ui/bill_import_page.dart';
import 'ui/ink_theme.dart';
import 'ui/ledger_page.dart';
import 'ui/settings_page.dart';
import 'ui/stats_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _installGlobalDiagnosticErrorHooks();
  runApp(const SnapLedgerApp());
}

void _installGlobalDiagnosticErrorHooks() {
  final repo = LedgerRepository();
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    previousOnError?.call(details);
    final msg = details.exceptionAsString();
    unawaited(
      _writeGlobalErrorBreadcrumb(repo, 'flutter_framework_error', msg),
    );
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    unawaited(
      _writeGlobalErrorBreadcrumb(repo, 'flutter_platform_error', '$error'),
    );
    return false;
  };
}

Future<void> _writeGlobalErrorBreadcrumb(
  LedgerRepository repo,
  String stage,
  String message,
) async {
  try {
    final cleanMsg = DiagnosticLogEntry.sanitizeText(message, maxLength: 320);
    final wroteNative = await IosGuideBridge.appendNativeDiagnosticLog(
      runId: 'flutter_error',
      source: 'flutter_app',
      level: 'error',
      stage: stage,
      message: cleanMsg,
    );
    if (!wroteNative) {
      await repo.appendDiagnosticLog(
        DiagnosticLogEntry(
          timestamp: DateTime.now(),
          runId: 'flutter_error',
          source: 'flutter_app',
          level: DiagnosticLogLevel.error,
          stage: stage,
          message: cleanMsg,
        ),
      );
    }
  } catch (_) {}
}

class SnapLedgerApp extends StatefulWidget {
  const SnapLedgerApp({super.key, this.controller});

  final LedgerController? controller;

  @override
  State<SnapLedgerApp> createState() => _SnapLedgerAppState();
}

class _SnapLedgerAppState extends State<SnapLedgerApp>
    with WidgetsBindingObserver {
  late final LedgerController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? LedgerController();
    _controller.initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.reloadFromDisk();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '海先生记账本',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: InkPalette.paperTop,
        colorScheme: ColorScheme.fromSeed(
          seedColor: InkPalette.inkSlate,
          primary: InkPalette.inkSlate,
          secondary: InkPalette.cinnabar,
          surface: InkPalette.paperTop,
        ),
        fontFamilyFallback: const [
          'PingFang SC',
          'Microsoft YaHei',
          'Helvetica Neue',
        ],
        snackBarTheme: SnackBarThemeData(
          backgroundColor: InkPalette.inkDeep,
          contentTextStyle: inkSerif(
            fontSize: 13,
            color: InkPalette.paperTop,
          ),
          behavior: SnackBarBehavior.floating,
          insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 108),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      home: _HomeShell(controller: _controller),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell({required this.controller});

  final LedgerController controller;

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> with WidgetsBindingObserver {
  int _tabIndex = 0;
  String? _queuedActionWhileLoading;
  String? _queuedDeepLinkTextWhileLoading;
  bool _isAddSheetOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_handleControllerReady);
    IosGuideBridge.registerQuickActionHandler(
      _handleQuickAction,
      onDeepLinkText: _handleDeepLinkText,
      onExternalLedgerChanged: () {
        if (!mounted) return;
        widget.controller.reloadFromDisk(
          triggerCloudSync: false,
          refreshNative: false,
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumePendingNativeActions();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleControllerReady);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _consumePendingNativeActions();
    }
  }

  void _handleControllerReady() {
    if (!mounted || widget.controller.isLoading) return;
    if (_queuedDeepLinkTextWhileLoading == null &&
        _queuedActionWhileLoading == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controller.isLoading) return;
      final queuedText = _queuedDeepLinkTextWhileLoading;
      _queuedDeepLinkTextWhileLoading = null;
      if (queuedText != null && queuedText.trim().isNotEmpty) {
        _handleDeepLinkText(queuedText);
        return;
      }
      final queuedAction = _queuedActionWhileLoading;
      _queuedActionWhileLoading = null;
      if (queuedAction != null) {
        _handleQuickAction(queuedAction);
      }
    });
  }

  Future<void> _consumePendingNativeActions() async {
    final pendingText = await IosGuideBridge.consumePendingDeepLinkText();
    if (pendingText != null && pendingText.trim().isNotEmpty && mounted) {
      _handleDeepLinkText(pendingText);
      return;
    }
    final pending = await IosGuideBridge.consumePendingQuickAction();
    if (pending != null && mounted) {
      _handleQuickAction(pending);
    }
  }

  void _handleDeepLinkText(String text) {
    if (!mounted || text.trim().isEmpty) return;
    if (widget.controller.isLoading) {
      _queuedDeepLinkTextWhileLoading = text;
      return;
    }
    _openAddSheet(openSmartPaste: true, initialSmartText: text);
  }

  void _handleQuickAction(String action) {
    if (!mounted) return;
    if (widget.controller.isLoading) {
      _queuedActionWhileLoading = action;
      return;
    }
    switch (action) {
      case 'quick_add':
        Navigator.of(context).popUntil((route) => route.isFirst);
        _openAddSheet(openSmartPaste: false);
      case 'smart_paste':
        Navigator.of(context).popUntil((route) => route.isFirst);
        _openAddSheet(openSmartPaste: true);
      case 'import_bill':
        Navigator.of(context).popUntil((route) => route.isFirst);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => BillImportPage(controller: widget.controller),
          ),
        );
      case 'open_ledger':
        Navigator.of(context).popUntil((route) => route.isFirst);
        if (_tabIndex != 0) {
          setState(() => _tabIndex = 0);
        }
      case 'open_stats':
        Navigator.of(context).popUntil((route) => route.isFirst);
        if (_tabIndex != 1) {
          setState(() => _tabIndex = 1);
        }
    }
  }

  Future<void> _openAddSheet({
    bool openSmartPaste = false,
    String? initialSmartText,
  }) async {
    if (_isAddSheetOpen) return;
    _isAddSheetOpen = true;
    TransactionRecord? saved;
    try {
      saved = await showModalBottomSheet<TransactionRecord>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => AddEditTransactionSheet(
          controller: widget.controller,
          openSmartPasteInitially: openSmartPaste,
          initialSmartText: initialSmartText,
        ),
      );
    } finally {
      _isAddSheetOpen = false;
    }
    if (!mounted || saved == null) return;
    final savedDate = saved.createdAt;
    final selected = widget.controller.selectedMonth;
    if (savedDate.year != selected.year || savedDate.month != selected.month) {
      final targetLabel = DateFormat('yyyy年M月').format(savedDate);
      showInkToast(
        context,
        '已记入 $targetLabel 账卷',
        actionLabel: '前往查看',
        onAction: () {
          widget.controller.selectMonth(savedDate);
          if (_tabIndex != 0) {
            setState(() => _tabIndex = 0);
          }
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        if (widget.controller.isLoading) {
          return const Scaffold(
            body: InkPaperViewport(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MrHaiSignatureWidget(
                      height: 44,
                      color: InkPalette.inkDeep,
                      showSealDot: true,
                    ),
                    SizedBox(height: 14),
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: InkPalette.inkSlate,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final pages = [
          LedgerPage(controller: widget.controller),
          StatsPage(controller: widget.controller),
          SettingsPage(controller: widget.controller),
        ];

        final topPad = MediaQuery.of(context).padding.top;

        return Scaffold(
          backgroundColor: const Color(0xFFDED8CA),
          body: InkPaperViewport(
            child: Stack(
              children: [
                Positioned.fill(
                  child: IndexedStack(index: _tabIndex, children: pages),
                ),
                if (topPad > 0)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: topPad + 14,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.72, 1.0],
                            colors: [
                              InkPalette.paperTop,
                              InkPalette.paperTop.withValues(alpha: 0.94),
                              InkPalette.paperTop.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: InkMountainBottomNav(
                    selectedIndex: _tabIndex,
                    onSelectTab: (idx) => setState(() => _tabIndex = idx),
                    onTapAdd: () => _openAddSheet(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
