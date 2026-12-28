import 'dart:async';

import 'package:flutter/material.dart';

import '../models/inventory_document.dart';
import '../services/document_storage_service.dart';
import '../services/export_service.dart';
import 'scan_screen.dart';

class DocumentListScreen extends StatefulWidget {
  const DocumentListScreen({super.key, this.loadDocuments});

  // Allows the screen to be tested without relying on the device file system.
  final Future<List<InventoryDocument>> Function()? loadDocuments;

  @override
  State<DocumentListScreen> createState() => _DocumentListScreenState();
}

class _DocumentListScreenState extends State<DocumentListScreen> {
  List<InventoryDocument> _documents = [];
  bool _isLoading = true;
  String? _loadError;
  final Set<String> _selectedDocumentPaths = {};

  bool get _isSelectionMode => _selectedDocumentPaths.isNotEmpty;

  void _toggleSelection(InventoryDocument document) {
    setState(() {
      if (!_selectedDocumentPaths.add(document.path)) {
        _selectedDocumentPaths.remove(document.path);
      }
    });
  }

  void _selectDocument(InventoryDocument document) {
    setState(() => _selectedDocumentPaths.add(document.path));
  }

  Future<void> _shareSelectedDocuments() async {
    final selected = _documents
        .where((document) => _selectedDocumentPaths.contains(document.path))
        .toList();
    if (selected.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);
    final shared = await ExportService.exportDocumentsToInventoryJson(selected);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          shared
              ? 'Передача ${selected.length} документов запущена'
              : 'Передача отменена или не удалась',
        ),
      ),
    );
    if (shared) setState(_selectedDocumentPaths.clear);
  }

  @override
  void initState() {
    super.initState();
    _loadDocuments();
  }

  Future<void> _loadDocuments() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    try {
      final documents = await (widget.loadDocuments?.call() ??
          DocumentStorageService.listDocuments());
      if (!mounted) return;
      setState(() {
        _documents = documents;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _openDocument(InventoryDocument document) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ScanScreen(document: document),
      ),
    );
    await _loadDocuments();
  }

  Future<void> _createAndOpenDocument() async {
    try {
      final document = await DocumentStorageService.createDocument();
      if (!mounted) return;
      await _openDocument(document);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось создать документ: $error')),
      );
    }
  }

  Future<bool> _confirmDelete(InventoryDocument document) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Удалить документ?'),
            content: Text(
              'Документ «${document.name}» и все его позиции будут удалены без возможности восстановления.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('ОТМЕНА'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('УДАЛИТЬ'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteDocument(InventoryDocument document) async {
    // Remove the row immediately after the swipe animation completes.
    setState(() {
      _documents.removeWhere((item) => item.path == document.path);
    });

    try {
      await DocumentStorageService.deleteDocument(document.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Документ удалён')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось удалить документ: $error')),
      );
      await _loadDocuments();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7F9),
      appBar: AppBar(
        title: Text(
          _isSelectionMode
              ? 'Выбрано: ${_selectedDocumentPaths.length}'
              : 'Документы инвентаризации',
        ),
        leading: _isSelectionMode
            ? IconButton(
                tooltip: 'Отменить выделение',
                onPressed: () => setState(_selectedDocumentPaths.clear),
                icon: const Icon(Icons.close),
              )
            : null,
        actions: _isSelectionMode
            ? [
                IconButton(
                  tooltip: 'Поделиться выбранными документами',
                  onPressed: _shareSelectedDocuments,
                  icon: const Icon(Icons.share),
                ),
              ]
            : [
                IconButton(
                  tooltip: 'Обновить список',
                  onPressed: _loadDocuments,
                  icon: const Icon(Icons.refresh),
                ),
              ],
      ),
      body: _buildBody(),
      floatingActionButton: _isSelectionMode
          ? null
          : FloatingActionButton(
              tooltip: 'Новая инвентаризация',
              onPressed: _createAndOpenDocument,
              backgroundColor: const Color(0xFF003387),
              child: const Icon(Icons.add, color: Colors.white),
            ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 40, color: Colors.red),
              const SizedBox(height: 12),
              const Text('Не удалось загрузить документы'),
              const SizedBox(height: 8),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _loadDocuments,
                child: const Text('ПОВТОРИТЬ'),
              ),
            ],
          ),
        ),
      );
    }

    if (_documents.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.inventory_2_outlined, size: 52, color: Colors.black38),
              SizedBox(height: 16),
              Text(
                'Нет документов инвентаризации.\nНажмите «+», чтобы создать новый.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: Colors.black54),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDocuments,
      child: ListView.separated(
        itemCount: _documents.length,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final document = _documents[index];
          return Dismissible(
            key: ValueKey(document.path),
            direction: _isSelectionMode
                ? DismissDirection.none
                : DismissDirection.endToStart,
            confirmDismiss: (_) => _confirmDelete(document),
            onDismissed: (_) => unawaited(_deleteDocument(document)),
            background: Container(
              margin: const EdgeInsets.symmetric(vertical: 2),
              decoration: BoxDecoration(
                color: Colors.red.shade600,
                borderRadius: BorderRadius.circular(4),
              ),
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 24),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.delete_outline, color: Colors.white, size: 28),
                  SizedBox(height: 4),
                  Text('Удалить', style: TextStyle(color: Colors.white)),
                ],
              ),
            ),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                selected: _selectedDocumentPaths.contains(document.path),
                selectedTileColor: const Color(0xFFE8F0FE),
                onLongPress: () => _selectDocument(document),
                onTap: () => _isSelectionMode
                    ? _toggleSelection(document)
                    : _openDocument(document),
                leading: _isSelectionMode
                    ? Icon(
                        _selectedDocumentPaths.contains(document.path)
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: const Color(0xFF003387),
                        size: 28,
                      )
                    : const Icon(
                        Icons.description_outlined,
                        color: Color(0xFF003387),
                        size: 30,
                      ),
                title: Text(
                  document.name,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Позиций: ${document.itemCount} · Обновлён: ${_formatDate(document.updatedAt)}',
                ),
                trailing: _isSelectionMode
                    ? null
                    : const Icon(Icons.chevron_right),
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatDate(DateTime dateTime) {
    return '${dateTime.day.toString().padLeft(2, '0')}.'
        '${dateTime.month.toString().padLeft(2, '0')}.'
        '${dateTime.year} '
        '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }
}
