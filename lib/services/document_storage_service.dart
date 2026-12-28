import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/inventory_document.dart';
import '../models/scanned_item.dart';

class DocumentStorageService {
  static const String _documentsFolderName = 'scan_erp_documents';

  static Future<Directory> _getDocumentsFolder() async {
    final baseDirectory = await getApplicationDocumentsDirectory();
    final folder = Directory(
      '${baseDirectory.path}${Platform.pathSeparator}$_documentsFolderName',
    );
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return folder;
  }

  static Future<List<InventoryDocument>> listDocuments() async {
    final folder = await _getDocumentsFolder();
    final entities = await folder
        .list(followLinks: false)
        .where((entity) =>
            entity is File && entity.path.toLowerCase().endsWith('.json'))
        .toList();

    final documents = <InventoryDocument>[];
    for (final entity in entities.whereType<File>()) {
      try {
        final data =
            jsonDecode(await entity.readAsString()) as Map<String, dynamic>;
        final items = data['items'] as List<dynamic>? ?? const [];
        documents.add(
          InventoryDocument(
            name: data['name'] as String? ?? _fileNameToTitle(entity.path),
            path: entity.path,
            updatedAt: DateTime.tryParse(data['updatedAt'] as String? ?? '') ??
                await entity.lastModified(),
            itemCount: items.length,
          ),
        );
      } catch (_) {
        // Keep damaged documents visible so that users can remove them.
        documents.add(
          InventoryDocument(
            name: _fileNameToTitle(entity.path),
            path: entity.path,
            updatedAt: await entity.lastModified(),
            itemCount: 0,
          ),
        );
      }
    }

    documents.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return documents;
  }

  static Future<InventoryDocument> createDocument() async {
    final folder = await _getDocumentsFolder();
    final now = DateTime.now();
    final id = now.microsecondsSinceEpoch.toString();
    final name = 'Инвентаризация ${_formatDate(now)}';
    final file = File(
      '${folder.path}${Platform.pathSeparator}document_$id.json',
    );

    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'name': name,
        'updatedAt': now.toIso8601String(),
        'items': <Map<String, dynamic>>[],
      }),
      flush: true,
    );

    return InventoryDocument(
      name: name,
      path: file.path,
      updatedAt: now,
      itemCount: 0,
    );
  }

  static Future<List<ScannedItem>> loadDocumentItems(String path) async {
    final file = File(path);
    if (!await file.exists()) return [];

    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final items = data['items'] as List<dynamic>? ?? const [];

    return items.whereType<Map<String, dynamic>>().map((item) {
      final fullContent = item['fullContent']?.toString() ?? '';
      return ScannedItem(
        fullContent: fullContent,
        displayTitle: item['displayTitle']?.toString() ?? 'Без названия',
        guid: item['guid']?.toString() ?? '',
        quantity: (item['quantity'] as num?)?.toInt() ?? 1,
      );
    }).toList();
  }

  static Future<void> saveDocumentItems({
    required InventoryDocument document,
    required List<ScannedItem> items,
  }) async {
    final file = File(document.path);
    final now = DateTime.now();

    final payload = {
      'name': document.name,
      'updatedAt': now.toIso8601String(),
      'items': items
          .map(
            (item) => {
              'fullContent': item.fullContent,
              'displayTitle': item.displayTitle,
              'guid': item.guid,
              'quantity': item.quantity,
            },
          )
          .toList(),
    };

    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
  }

  static Future<void> deleteDocument(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  static String _fileNameToTitle(String path) {
    final fullName = path.split(Platform.pathSeparator).last;
    return fullName.replaceAll(RegExp(r'\.json$', caseSensitive: false), '');
  }

  static String _formatDate(DateTime dateTime) {
    return '${dateTime.day.toString().padLeft(2, '0')}.'
        '${dateTime.month.toString().padLeft(2, '0')}.'
        '${dateTime.year} '
        '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }
}
