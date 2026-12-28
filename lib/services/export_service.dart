import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../models/inventory_document.dart';

class ExportService {
  /// Shares the original local document JSON without changing its structure.
  static Future<bool> exportDocument(InventoryDocument document) {
    return exportDocuments([document]);
  }

  /// Shares selected local document JSON files as-is.
  static Future<bool> exportDocuments(
    List<InventoryDocument> documents,
  ) async {
    if (documents.isEmpty) return false;

    try {
      final files = <XFile>[];
      for (final document in documents) {
        final file = File(document.path);
        if (!await file.exists()) {
          throw FileSystemException(
            'Файл документа не найден',
            document.path,
          );
        }

        final fileName = file.uri.pathSegments.isNotEmpty
            ? file.uri.pathSegments.last
            : 'document.json';
        files.add(
          XFile(
            file.path,
            mimeType: 'application/json',
            name: fileName,
          ),
        );
      }

      final result = await Share.shareXFiles(
        files,
        subject: 'Инвентаризация',
        text: documents.length == 1
            ? 'Документ инвентаризации'
            : 'Документы инвентаризации',
      );

      return result.status == ShareResultStatus.success;
    } catch (error, stackTrace) {
      debugPrint('Ошибка передачи документа: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }
}