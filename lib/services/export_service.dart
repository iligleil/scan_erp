import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/scanned_item.dart';

class ExportService {
  /// Builds the inventory JSON and opens the native Android share sheet.
  /// Returns true when Android reports that a target app was selected.
  /// Dismissing the share sheet or an error returns false.
  static Future<bool> exportToInventoryJson(List<ScannedItem> items) async {
    if (items.isEmpty) return false;

    try {
      final List<Map<String, dynamic>> exportData = items.map((item) {
        Map<String, dynamic> details = {};
        try {
          details = jsonDecode(item.fullContent) as Map<String, dynamic>;
        } catch (e) {
          final RegExp guidRegex =
              RegExp(r'"GUID":\s*"([^"]+)"', caseSensitive: false);
          final RegExp orgRegex =
              RegExp(r'"ORG":\s*"([^"]+)"', caseSensitive: false);
          details = {
            "ORG": orgRegex.firstMatch(item.fullContent)?.group(1) ?? "",
            "GUID": guidRegex.firstMatch(item.fullContent)?.group(1) ?? "",
          };
        }

        return {
          "ORG": details["ORG"] ?? "",
          "NAME": item.displayTitle,
          "GUID": details["GUID"] ?? item.guid,
          "COUNT": item.quantity,
        };
      }).toList();

      final String jsonString =
          const JsonEncoder.withIndent('  ').convert(exportData);
      final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonString));

      final now = DateTime.now();
      final timestamp =
          "${now.year}${now.month.toString().padLeft(2, '0')}"
          "${now.day.toString().padLeft(2, '0')}_"
          "${now.hour.toString().padLeft(2, '0')}"
          "${now.minute.toString().padLeft(2, '0')}"
          "${now.second.toString().padLeft(2, '0')}";
      final fileName = "inventory_$timestamp.json";

      // Share a real file URI so receiving apps (including Express) can open it.
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      final result = await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/json', name: fileName)],
        subject: 'Инвентаризация',
        text: 'Документ инвентаризации',
      );

      return result.status == ShareResultStatus.success;
    } catch (e, stackTrace) {
      debugPrint("Ошибка передачи документа: $e");
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }
}