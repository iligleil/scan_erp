import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/inventory_document.dart';
import '../models/scanned_item.dart';
import '../services/document_storage_service.dart';
import '../services/export_service.dart';
import '../services/scanner_parser.dart';

class ScanScreen extends StatefulWidget {
  final InventoryDocument document;

  const ScanScreen({super.key, required this.document});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  static const EventChannel _clipboardChannel =
      EventChannel('scan_erp/clipboard_stream');
  static const EventChannel _batteryChannel =
      EventChannel('scan_erp/battery_stream');
  static const int _lowBatteryThreshold = 5;

  final List<ScannedItem> _scannedItems = [];
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  StreamSubscription<dynamic>? _clipboardSubscription;
  StreamSubscription<dynamic>? _batterySubscription;
  Future<void> _saveQueue = Future<void>.value();

  bool _isBlockScanner = false;
  bool _hasUnsavedChanges = false;
  bool _isExitDialogOpen = false;
  List<ScannedItem> _savedItemsSnapshot = [];
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _lowBatteryPromptShown = false;
  bool _lowBatteryDialogOpen = false;
  int? _batteryLevel;
  ScannedItem? _lastItem;

  @override
  void initState() {
    super.initState();
    _loadDocument();
    _listenClipboardScanner();
    _listenBattery();
    _initFocus();
  }

  @override
  void dispose() {
    _clipboardSubscription?.cancel();
    _batterySubscription?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadDocument() async {
    try {
      final items =
          await DocumentStorageService.loadDocumentItems(widget.document.path);
      if (!mounted) return;
      setState(() {
        _scannedItems
          ..clear()
          ..addAll(items);
        _lastItem = items.isEmpty ? null : items.first;
        _savedItemsSnapshot = _copyItems(items);
        _hasUnsavedChanges = false;
        _isLoading = false;
      });
      _maybeShowLowBatteryPrompt();
    } catch (error) {
      debugPrint('Не удалось открыть документ: $error');
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _isLoading = false;
      });
    }
  }

  void _listenClipboardScanner() {
    _clipboardSubscription =
        _clipboardChannel.receiveBroadcastStream().listen((dynamic data) {
      final value = data?.toString().trim() ?? '';
      if (value.isNotEmpty) _processCode(value);
    }, onError: (Object error) {
      debugPrint('Ошибка получения данных сканера: $error');
    });
  }

  void _listenBattery() {
    _batterySubscription =
        _batteryChannel.receiveBroadcastStream().listen((dynamic data) {
      final level = data is num ? data.toInt() : int.tryParse('$data');
      if (level == null || !mounted) return;
      setState(() => _batteryLevel = level);
      _maybeShowLowBatteryPrompt();
    }, onError: (Object error) {
      debugPrint('Не удалось получить уровень заряда ТСД: $error');
    });
  }

  void _initFocus() {
    Future.delayed(const Duration(milliseconds: 600), _requestFocus);
  }

  void _requestFocus() {
    if (mounted && !_isLoading && !_loadFailed) {
      _focusNode.requestFocus();
    }
  }

  List<ScannedItem> _copyItems(List<ScannedItem> items) => items
      .map(
        (item) => ScannedItem(
          fullContent: item.fullContent,
          displayTitle: item.displayTitle,
          guid: item.guid,
          quantity: item.quantity,
        ),
      )
      .toList();

  void _markChanged() {
    _hasUnsavedChanges = true;
  }

  bool _itemsEqual(List<ScannedItem> first, List<ScannedItem> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      final a = first[index];
      final b = second[index];
      if (a.fullContent != b.fullContent ||
          a.displayTitle != b.displayTitle ||
          a.guid != b.guid ||
          a.quantity != b.quantity) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _persist([List<ScannedItem>? items]) async {
    final snapshot = _copyItems(items ?? _scannedItems);

    final saveOperation = _saveQueue
        .catchError((Object _) {})
        .then(
          (_) => DocumentStorageService.saveDocumentItems(
            document: widget.document,
            items: snapshot,
          ),
        );
    _saveQueue = saveOperation;

    try {
      await saveOperation;
      return true;
    } catch (error, stackTrace) {
      debugPrint('Не удалось сохранить документ: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ошибка сохранения документа. Проверьте память ТСД.'),
          ),
        );
      }
      return false;
    }
  }

  void _processCode(String rawCode) {
    if (_isBlockScanner || _isLoading || _loadFailed || _isExitDialogOpen) return;

    final result = ScannerParser.parseRawCode(rawCode);
    final scannedGuid = result['guid']?.toString() ?? '';

    setState(() {
      _isBlockScanner = true;
      _markChanged();

      final index = _scannedItems.indexWhere((item) {
        if (scannedGuid.isNotEmpty) return item.guid == scannedGuid;
        return item.guid.isEmpty && item.displayTitle == result['title'];
      });

      if (index != -1) {
        _scannedItems[index].quantity++;
        final item = _scannedItems.removeAt(index);
        _scannedItems.insert(0, item);
        _lastItem = item;
      } else {
        final item = ScannedItem(
          fullContent: result['cleanJson']?.toString() ?? rawCode,
          displayTitle: result['title']?.toString() ?? 'Без названия',
          guid: scannedGuid,
          quantity: 1,
        );
        _scannedItems.insert(0, item);
        _lastItem = item;
      }

      _controller.value = TextEditingValue.empty;
    });

    unawaited(_persist());
    _maybeShowLowBatteryPrompt();

    Future.delayed(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _controller.clear();
      setState(() => _isBlockScanner = false);
      _requestFocus();
    });
  }

  void _maybeShowLowBatteryPrompt() {
    if (!mounted ||
        _batteryLevel == null ||
        _batteryLevel! > _lowBatteryThreshold ||
        _scannedItems.isEmpty ||
        _lowBatteryPromptShown ||
        _lowBatteryDialogOpen) {
      return;
    }

    _lowBatteryPromptShown = true;
    _lowBatteryDialogOpen = true;
    _showLowBatteryDialog();
  }

  Future<void> _showLowBatteryDialog() async {
    final messenger = ScaffoldMessenger.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Низкий заряд ТСД'),
        content: Text(
          'Заряд сканера составляет $_batteryLevel%. '
          'Документ уже сохранён на устройстве. Рекомендуем также передать его в Express.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('ПОЗЖЕ'),
          ),
          FilledButton(
            onPressed: () async {
              final shared = await _shareDocument();
              if (!mounted || !dialogContext.mounted) return;
              if (shared) {
                Navigator.of(dialogContext).pop();
                messenger.showSnackBar(
                  const SnackBar(content: Text('Передача документа запущена')),
                );
              } else {
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Передача отменена или не удалась'),
                  ),
                );
              }
            },
            child: const Text('ПЕРЕДАТЬ'),
          ),
        ],
      ),
    );
    _lowBatteryDialogOpen = false;
  }

  Future<bool> _shareDocument() async {
    if (_scannedItems.isEmpty) return false;
    _focusNode.unfocus();
    await _saveQueue.catchError((Object _) {});
    final shared =
        await ExportService.exportToInventoryJson(_scannedItems);
    if (mounted) _requestFocus();
    return shared;
  }

  Future<void> _showEditDialog(ScannedItem item) async {
    final qtyController =
        TextEditingController(text: item.quantity.toString());
    final details = ScannerParser.getDetails(item.fullContent);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            item.displayTitle,
            style: const TextStyle(color: Color(0xFF003387)),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Количество:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.remove_circle_outline,
                        color: Colors.red,
                        size: 35,
                      ),
                      onPressed: () {
                        if (item.quantity <= 1) return;
                        setDialogState(() => item.quantity--);
                        _markChanged();
                        qtyController.text = item.quantity.toString();
                        setState(() {});
                        unawaited(_persist());
                      },
                    ),
                    SizedBox(
                      width: 60,
                      child: TextField(
                        controller: qtyController,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (value) {
                          final quantity = int.tryParse(value);
                          if (quantity == null || quantity < 1) return;
                          item.quantity = quantity;
                          _markChanged();
                          setState(() {});
                          unawaited(_persist());
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.add_circle_outline,
                        color: Color(0xFF43B02A),
                        size: 35,
                      ),
                      onPressed: () {
                        setDialogState(() => item.quantity++);
                        _markChanged();
                        qtyController.text = item.quantity.toString();
                        setState(() {});
                        unawaited(_persist());
                      },
                    ),
                  ],
                ),
                const Divider(height: 30),
                const Text(
                  'Детали объекта:',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.blueGrey,
                  ),
                ),
                const SizedBox(height: 10),
                ...details.entries.map(
                  (entry) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      '${entry.key}: ${entry.value}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('ГОТОВО'),
            ),
          ],
        ),
      ),
    );

    qtyController.dispose();
    _requestFocus();
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Очистить документ?'),
            content: const Text(
              'Все отсканированные позиции будут удалены из этого документа.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('ОТМЕНА'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('УДАЛИТЬ'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed || !mounted) return;
    setState(() {
      _scannedItems.clear();
      _lastItem = null;
      _markChanged();
    });
    await _persist();
    _requestFocus();
  }

  Widget _buildScannerInput() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: true,
        readOnly: true,
        enableInteractiveSelection: false,
        showCursor: false,
        maxLines: 1,
        keyboardType: TextInputType.none,
        decoration: InputDecoration(
          labelText: _isBlockScanner ? 'ПРИНЯТО' : 'СКАНЕР ГОТОВ (CLIPBOARD)',
          labelStyle: TextStyle(
            color: _isBlockScanner ? Colors.orange : const Color(0xFF43B02A),
            fontWeight: FontWeight.bold,
          ),
          helperText: _batteryLevel == null
              ? 'Данные сканера поступают через буфер обмена'
              : 'ТСД: $_batteryLevel% заряда',
          filled: true,
          fillColor: _isBlockScanner
              ? Colors.orange.shade50
              : const Color(0xFFF6FFF4),
          prefixIcon: Icon(
            Icons.qr_code_scanner,
            color: _isBlockScanner ? Colors.orange : const Color(0xFF43B02A),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(
              color: Color(0xFF43B02A),
              width: 2,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(
              color: Color(0xFF43B02A),
              width: 2.5,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildItemList() {
    return ListView.builder(
      itemCount: _scannedItems.length,
      itemBuilder: (context, index) {
        final item = _scannedItems[index];
        final isLatest = item == _lastItem;

        return Dismissible(
          key: ObjectKey(item),
          direction: DismissDirection.endToStart,
          background: Container(
            color: Colors.red,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          onDismissed: (_) {
            setState(() {
              _scannedItems.remove(item);
              if (_lastItem == item) _lastItem = null;
              _markChanged();
            });
            unawaited(_persist());
          },
          child: Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            elevation: isLatest ? 8 : 1,
            color: isLatest ? const Color(0xFFF0F9EE) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: isLatest
                    ? const Color(0xFF43B02A)
                    : Colors.transparent,
                width: 2,
              ),
            ),
            child: ListTile(
              onTap: () => _showEditDialog(item),
              leading: isLatest
                  ? const Icon(
                      Icons.stars,
                      color: Color(0xFF43B02A),
                      size: 30,
                    )
                  : Container(
                      width: 4,
                      height: 30,
                      color: const Color(0xFF003387),
                    ),
              title: Text(
                item.displayTitle,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isLatest ? const Color(0xFF43B02A) : Colors.black87,
                ),
              ),
              subtitle: Text('Количество: ${item.quantity}'),
              trailing: isLatest
                  ? const Text(
                      'СВЕЖИЙ',
                      style: TextStyle(
                        color: Color(0xFF43B02A),
                        fontWeight: FontWeight.bold,
                        fontSize: 10,
                      ),
                    )
                  : const Icon(Icons.edit_note),
            ),
          ),
        );
      },
    );
  }


  Future<void> _saveManually() async {
    final messenger = ScaffoldMessenger.of(context);
    final snapshot = _copyItems(_scannedItems);
    final saved = await _persist(snapshot);
    if (!mounted || !saved) return;

    setState(() {
      _savedItemsSnapshot = snapshot;
      _hasUnsavedChanges = !_itemsEqual(_scannedItems, snapshot);
    });
    messenger.showSnackBar(
      const SnackBar(content: Text('Документ сохранён')),
    );
  }

  Future<void> _confirmExit() async {
    if (!_hasUnsavedChanges || _isExitDialogOpen) return;
    _isExitDialogOpen = true;

    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Сохранить изменения?'),
        content: const Text(
          'В документ внесены изменения. Сохранить их перед выходом?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('ПРОДОЛЖИТЬ'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('discard'),
            child: const Text('НЕ СОХРАНЯТЬ'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('save'),
            child: const Text('СОХРАНИТЬ'),
          ),
        ],
      ),
    );

    if (!mounted) {
      _isExitDialogOpen = false;
      return;
    }
    if (choice == null || choice == 'cancel') {
      _isExitDialogOpen = false;
      return;
    }

    if (choice == 'save') {
      final snapshot = _copyItems(_scannedItems);
      final saved = await _persist(snapshot);
      if (!mounted || !saved) {
        _isExitDialogOpen = false;
        return;
      }
      _savedItemsSnapshot = snapshot;
    } else {
      setState(() {
        _scannedItems
          ..clear()
          ..addAll(_copyItems(_savedItemsSnapshot));
        _lastItem = _scannedItems.isEmpty ? null : _scannedItems.first;
      });
      final restored = await _persist();
      if (!mounted || !restored) {
        _isExitDialogOpen = false;
        return;
      }
    }

    if (!mounted) return;
    setState(() => _hasUnsavedChanges = false);
    _isExitDialogOpen = false;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_confirmExit());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F7F9),
        appBar: AppBar(
          title: Text(widget.document.name),
          actions: [
            IconButton(
              tooltip: 'Очистить документ',
              icon: const Icon(Icons.delete_sweep_outlined, size: 28),
              onPressed: _isLoading || _scannedItems.isEmpty
                  ? null
                  : _confirmClear,
            ),
            IconButton(
              tooltip: 'Передать в Express',
              icon: const Icon(Icons.share),
              onPressed: _isLoading || _scannedItems.isEmpty
                  ? null
                  : () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final shared = await _shareDocument();
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            shared
                                ? 'Передача документа запущена'
                                : 'Передача отменена или не удалась',
                          ),
                        ),
                      );
                    },
            ),
          ],
        ),
        floatingActionButton: _isLoading || _loadFailed
            ? null
            : FloatingActionButton.extended(
                onPressed: _saveManually,
                backgroundColor: const Color(0xFF003387),
                foregroundColor: Colors.white,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Сохранить'),
              ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Не удалось открыть документ'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () {
                            setState(() {
                              _isLoading = true;
                              _loadFailed = false;
                            });
                            _loadDocument();
                          },
                          child: const Text('ПОВТОРИТЬ'),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      _buildScannerInput(),
                      Expanded(child: _buildItemList()),
                    ],
                  ),
      ),
    );
  }
}
