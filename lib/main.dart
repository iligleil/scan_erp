import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/scanned_item.dart';
import 'services/export_service.dart';
import 'services/scanner_parser.dart';

void main() => runApp(MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Calibri',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF003387),
          primary: const Color(0xFF003387),
          secondary: const Color(0xFF43B02A),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF003387),
          foregroundColor: Colors.white,
          elevation: 0,
          titleTextStyle: TextStyle(
              fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.zero),
        ),
      ),
      home: const InventoryScreen(),
      debugShowCheckedModeBanner: false,
    ));

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  static const EventChannel _clipboardChannel =
      EventChannel('scan_erp/clipboard_stream');
  static const EventChannel _batteryChannel =
      EventChannel('scan_erp/battery_stream');

  static const int _lowBatteryThreshold = 5;

  final List<ScannedItem> _scannedItems = [];
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _isBlockScanner = false;
  bool _exitDialogOpen = false;
  bool _lowBatteryDialogOpen = false;
  bool _lowBatteryPromptShown = false;
  int? _batteryLevel;

  StreamSubscription<dynamic>? _clipboardSubscription;
  StreamSubscription<dynamic>? _batterySubscription;
  ScannedItem? _lastItem;

  @override
  void initState() {
    super.initState();
    _initFocus();
    _listenClipboardScanner();
    _listenBattery();
  }

  @override
  void dispose() {
    _clipboardSubscription?.cancel();
    _batterySubscription?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _listenClipboardScanner() {
    _clipboardSubscription =
        _clipboardChannel.receiveBroadcastStream().listen((dynamic data) {
      final value = data?.toString().trim() ?? '';
      if (value.isNotEmpty) {
        _processCode(value);
      }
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

  void _maybeShowLowBatteryPrompt() {
    if (!mounted ||
        _batteryLevel == null ||
        _batteryLevel! > _lowBatteryThreshold ||
        _scannedItems.isEmpty ||
        _lowBatteryPromptShown ||
        _lowBatteryDialogOpen ||
        _exitDialogOpen) {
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
          'Рекомендуем передать текущую инвентаризацию, чтобы не потерять данные.',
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

  void _initFocus() =>
      Future.delayed(const Duration(milliseconds: 600), () => _requestFocus());

  void _requestFocus() {
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _handleExit() async {
    if (_exitDialogOpen || _lowBatteryDialogOpen || !mounted) return;

    if (_scannedItems.isEmpty) {
      await SystemNavigator.pop();
      return;
    }

    _exitDialogOpen = true;
    final decision = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Передать инвентаризацию?'),
        content: Text(
          'В документе ${_scannedItems.length} '
          '${_scannedItems.length == 1 ? 'позиция' : 'позиций'}. '
          'При выходе без передачи данные будут потеряны.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('ОСТАТЬСЯ'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('discard'),
            child: const Text('ВЫЙТИ БЕЗ ПЕРЕДАЧИ'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('save'),
            child: const Text('ПЕРЕДАТЬ'),
          ),
        ],
      ),
    );

    _exitDialogOpen = false;
    if (!mounted || decision == null || decision == 'cancel') return;

    if (decision == 'discard') {
      await SystemNavigator.pop();
      return;
    }

    if (decision == 'save') {
      final shared = await _shareDocument();
      if (shared && mounted) {
        await SystemNavigator.pop();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Передача отменена или не удалась. Вы остались в документе.'),
          ),
        );
      }
    }
  }

  Future<bool> _shareDocument() async {
    if (_scannedItems.isEmpty) return false;
    _focusNode.unfocus();
    final shared = await ExportService.exportToInventoryJson(_scannedItems);
    if (mounted) _requestFocus();
    return shared;
  }

  void _processCode(String rawCode) {
    if (_isBlockScanner) return;

    final result = ScannerParser.parseRawCode(rawCode);
    final String scannedGuid = result['guid']?.toString() ?? '';

    setState(() {
      _isBlockScanner = true;

      // GUID идентифицирует объект: одинаковые наименования с разными GUID
      // должны оставаться отдельными строками. Для старых QR без GUID
      // сохраняем прежнее объединение по наименованию.
      final int idx = _scannedItems.indexWhere((item) {
        if (scannedGuid.isNotEmpty) {
          return item.guid == scannedGuid;
        }
        return item.guid.isEmpty && item.displayTitle == result['title'];
      });

      if (idx != -1) {
        _scannedItems[idx].quantity++;
        final item = _scannedItems.removeAt(idx);
        _scannedItems.insert(0, item);
        _lastItem = item;
      } else {
        final newItem = ScannedItem(
          fullContent: result['cleanJson'],
          displayTitle: result['title'],
          guid: scannedGuid,
          quantity: 1,
        );
        _scannedItems.insert(0, newItem);
        _lastItem = newItem;
      }

      _controller.value = TextEditingValue.empty;
    });

    _maybeShowLowBatteryPrompt();

    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) {
        _controller.clear();
        setState(() => _isBlockScanner = false);
        _requestFocus();
      }
    });
  }

  void _showEditDialog(ScannedItem item) {
    final TextEditingController qtyController =
        TextEditingController(text: item.quantity.toString());
    final Map<String, dynamic> details =
        ScannerParser.getDetails(item.fullContent);

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(item.displayTitle,
              style: const TextStyle(color: Color(0xFF003387))),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Количество:",
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline,
                          color: Colors.red, size: 35),
                      onPressed: () {
                        if (item.quantity > 1) {
                          setDialogState(() => item.quantity--);
                          qtyController.text = item.quantity.toString();
                          setState(() {});
                        }
                      },
                    ),
                    SizedBox(
                      width: 60,
                      child: TextField(
                        controller: qtyController,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        onChanged: (val) {
                          final int? n = int.tryParse(val);
                          if (n != null) {
                            item.quantity = n;
                            setState(() {});
                          }
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline,
                          color: Color(0xFF43B02A), size: 35),
                      onPressed: () {
                        setDialogState(() => item.quantity++);
                        qtyController.text = item.quantity.toString();
                        setState(() {});
                      },
                    ),
                  ],
                ),
                const Divider(height: 30),
                const Text("Детали объекта:",
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                const SizedBox(height: 10),
                ...details.entries.map((e) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text("${e.key}: ${e.value}",
                          style: const TextStyle(fontSize: 12)),
                    )),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("ГОТОВО")),
          ],
        ),
      ),
    ).then((_) => _requestFocus());
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleExit();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F7F9),
        appBar: AppBar(
          title: const Text('Инвентаризация ERP'),
          actions: [
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined, size: 28),
              onPressed: () {
                if (_scannedItems.isNotEmpty) _confirmClear();
              },
            ),
            const SizedBox(width: 10),
          ],
        ),
        body: Column(
          children: [
            _buildScannerInput(),
            Expanded(child: _buildItemList()),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final shared = await _shareDocument();
            if (shared && mounted) {
              messenger.showSnackBar(
                const SnackBar(content: Text('Передача документа запущена')),
              );
            }
          },
          backgroundColor: const Color(0xFF003387),
          child: const Icon(Icons.share, color: Colors.white),
        ),
      ),
    );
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
        decoration: InputDecoration(
          labelText:
              _isBlockScanner ? 'ПРИНЯТО' : 'СКАНЕР ГОТОВ (CLIPBOARD)',
          labelStyle: TextStyle(
            color: _isBlockScanner ? Colors.orange : const Color(0xFF43B02A),
            fontWeight: FontWeight.bold,
          ),
          helperText: _batteryLevel == null
              ? 'ТСД отправляет данные через буфер обмена автоматически'
              : 'ТСД: $_batteryLevel% заряда',
          filled: true,
          fillColor: _isBlockScanner
              ? Colors.orange.shade50
              : const Color(0xFFF6FFF4),
          prefixIcon: Icon(
            Icons.qr_code_scanner,
            color:
                _isBlockScanner ? Colors.orange : const Color(0xFF43B02A),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide:
                const BorderSide(color: Color(0xFF43B02A), width: 2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide:
                const BorderSide(color: Color(0xFF43B02A), width: 2.5),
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
        final bool isLatest = item == _lastItem;

        return Dismissible(
          key: ObjectKey(item),
          direction: DismissDirection.endToStart,
          background: Container(
              color: Colors.red,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 20),
              child: const Icon(Icons.delete, color: Colors.white)),
          onDismissed: (_) => setState(() {
            _scannedItems.removeAt(index);
            if (_lastItem == item) _lastItem = null;
          }),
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
                  width: 2),
            ),
            child: ListTile(
              onTap: () => _showEditDialog(item),
              leading: isLatest
                  ? const Icon(Icons.stars,
                      color: Color(0xFF43B02A), size: 30)
                  : Container(
                      width: 4,
                      height: 30,
                      color: const Color(0xFF003387)),
              title: Text(
                item.displayTitle,
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isLatest
                        ? const Color(0xFF43B02A)
                        : Colors.black87),
              ),
              subtitle: Text("Количество: ${item.quantity}"),
              trailing: isLatest
                  ? const Text("СВЕЖИЙ",
                      style: TextStyle(
                          color: Color(0xFF43B02A),
                          fontWeight: FontWeight.bold,
                          fontSize: 10))
                  : const Icon(Icons.edit_note),
            ),
          ),
        );
      },
    );
  }

  void _confirmClear() {
    showDialog(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Очистить всё?'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('ОТМЕНА')),
                TextButton(
                    onPressed: () {
                      setState(() {
                        _scannedItems.clear();
                        _lastItem = null;
                      });
                      Navigator.pop(context);
                      _requestFocus();
                    },
                    child: const Text('УДАЛИТЬ',
                        style: TextStyle(color: Colors.red))),
              ],
            ));
  }
}