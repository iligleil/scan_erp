import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import '../models/scanned_item.dart';

class ExportService {
  /// Returns true only when the user selected a destination and the file was saved.
  /// Cancelling the save dialog or an export error returns false.
  static Future<bool> exportToInventoryJson(List<ScannedItem> items) async {
    if (items.isEmpty) return false;

    try {
      final List<Map<String, dynamic>> exportData = items.map((item) {
        Map<String, dynamic> details = {};
        try {
          details = jsonDecode(item.fullContent);
        } catch (e) {
          final RegExp guidRegex = RegExp(r'"GUID":\s*"([^"]+)"', caseSensitive: false);
          final RegExp orgRegex = RegExp(r'"ORG":\s*"([^"]+)"', caseSensitive: false);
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
          "${now.year}${now.month}${now.day}_${now.hour}${now.minute}";
      final fileName = "inventory_$timestamp.json";

      final String? savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Сохранить результат',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );

      return savedPath != null && savedPath.isNotEmpty;
    } catch (e) {
      print("Ошибка экспорта: $e");
      return false;
    }
  }
}