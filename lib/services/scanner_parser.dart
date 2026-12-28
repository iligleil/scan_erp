import 'dart:convert';

class ScannerParser {
  static Map<String, dynamic> parseRawCode(String rawCode) {
    String input = rawCode.trim();

    // 1. Поиск начала объекта (как в старой версии)
    int start = input.indexOf('{');
    if (start == -1) {
      return {'title': "Ошибка", 'guid': '', 'cleanJson': input};
    }

    // 2. Обрезка дублей (как в старой версии)
    int nextStart = input.indexOf('{', start + 1);
    String workingPart =
        (nextStart != -1) ? input.substring(start, nextStart) : input.substring(start);
    workingPart = workingPart.trim();

    // 3. Исправление скобки (как в старой версии)
    if (!workingPart.endsWith('}')) {
      workingPart = '$workingPart}';
    }

    String displayTitle = "Объект";
    String guid = '';
    String cleanJsonForStorage = workingPart;

    try {
      final Map<String, dynamic> data = jsonDecode(workingPart);
      cleanJsonForStorage = jsonEncode(data);

      final String nameKey = data.keys.firstWhere(
        (k) => k.toUpperCase() == 'NAME',
        orElse: () => '',
      );
      displayTitle = nameKey.isNotEmpty
          ? data[nameKey].toString()
          : "Без названия";

      final String guidKey = data.keys.firstWhere(
        (k) => k.toUpperCase() == 'GUID',
        orElse: () => '',
      );
      guid = guidKey.isNotEmpty ? (data[guidKey]?.toString().trim() ?? '') : '';
    } catch (e) {
      // План Б: Регулярки для повреждённого JSON.
      RegExp nameRegex = RegExp(r'"NAME":\s*"([^"]+)"', caseSensitive: false);
      RegExp guidRegex = RegExp(r'"GUID":\s*"([^"]+)"', caseSensitive: false);
      displayTitle = nameRegex.firstMatch(workingPart)?.group(1) ?? "Ошибка разбора";
      guid = guidRegex.firstMatch(workingPart)?.group(1)?.trim() ?? '';
      // Сохраняем строку целиком, чтобы GUID не пропал.
      cleanJsonForStorage = workingPart.replaceAll(RegExp(r'\s+'), ' ');
    }

    return {
      'title': displayTitle,
      'guid': guid,
      'cleanJson': cleanJsonForStorage,
    };
  }

  static Map<String, dynamic> getDetails(String content) {
    try {
      return jsonDecode(content);
    } catch (e) {
      return {"Сырые данные": content};
    }
  }
}