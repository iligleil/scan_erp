import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/inventory_document.dart';
import '../models/scanned_item.dart';
import 'document_storage_service.dart';

class ExportService {
  /// Builds the inventory JSON and opens the native Android share sheet.
  /// Returns true when Android reports that a target app was selected.
  /// Dismissing the share sheet or an error returns false.
  static Future<bool> exportToInventoryJson(List<ScannedItem> items) async {
    if (items.isEmpty) return false;
    return _shareItemGroups([items], ['inventory_${_timestamp()}.json']);
  }

  /// Shares several local inventory documents as separate JSON files.
  static Future<bool> exportDocumentsToInventoryJson(
    List<InventoryDocument> documents,
  ) async {
    if (documents.isEmpty) return false;

    try {
      final groups = <List<ScannedItem>>[];
      final names = <String>[];
      final timestamp = _timestamp();
      for (var index = 0; index < documents.length; index++) {
        groups.add(
          await DocumentStorageService.loadDocumentItems(documents[index].path),
        );
        names.add('inventory_${timestamp}_${index + 1}.json');
      }
      return _shareItemGroups(groups, names);
    } catch (error, stackTrace) {
      debugPrint('Ошибка подготовки документов к передаче: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  static Future<bool> _shareItemGroups(
    List<List<ScannedItem>> groups,
    List<String> fileNames,
  ) async {
    try {
      final directory = await getTemporaryDirectory();
      final files = <XFile>[];

      for (var index = 0; index < groups.length; index++) {
        final exportData = groups[index].map(_toExportItem).toList();
        final jsonString =
            const JsonEncoder.withIndent('  ').convert(exportData);
        final bytes = Uint8List.fromList(utf8.encode(jsonString));
        final file = File('${directory.path}/${fileNames[index]}');
        await file.writeAsBytes(bytes, flush: true);
        files.add(
          XFile(file.path, mimeType: 'application/json', name: fileNames[index]),
        );
      }

      final result = await Share.shareXFiles(
        files,
        subject: 'Инвентаризация',
        text: 'Документы инвентаризации',
      );
      return result.status == ShareResultStatus.success;
    } catch (error, stackTrace) {
      debugPrint('Ошибка передачи документа: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  static Map<String, dynamic> _toExportItem(ScannedItem item) {
    Map<String, dynamic> details = {};
    try {
      details = jsonDecode(item.fullContent) as Map<String, dynamic>;
    } catch (_) {
      final guidRegex =
          RegExp(r'"GUID":\s*"([^"]+)"', caseSensitive: false);
      final orgRegex =
          RegExp(r'"ORG":\s*"([^"]+)"', caseSensitive: false);
      details = {
        'ORG': orgRegex.firstMatch(item.fullContent)?.group(1) ?? '',
        'GUID': guidRegex.firstMatch(item.fullContent)?.group(1) ?? '',
      };
    }

    return {
      'ORG': details['ORG'] ?? '',
      'NAME': item.displayTitle,
      'GUID': details['GUID'] ?? item.guid,
      'COUNT': item.quantity,
    };
  }

  static String _timestamp() {
    final now = DateTime.now();
    return '${now.year}${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}_'
        '${now.millisecond.toString().padLeft(3, '0')}';
  }
}