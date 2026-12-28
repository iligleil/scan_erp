import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scan_erp/screens/document_list_screen.dart';
import 'package:scan_erp/models/inventory_document.dart';
import 'package:scan_erp/models/scanned_item.dart';
import 'package:scan_erp/services/document_storage_service.dart';
import 'package:scan_erp/services/scanner_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('scan_erp_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return temporaryDirectory.path;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('parses QR payload without losing GUID', () {
    final result = ScannerParser.parseRawCode(
      '{"NAME":"Тестовый объект","GUID":"11111111-2222-3333-4444-555555555555"}',
    );

    expect(result['title'], 'Тестовый объект');
    expect(result['guid'], '11111111-2222-3333-4444-555555555555');
  });

  test('stores inventory documents locally and reloads their items', () async {
    final document = await DocumentStorageService.createDocument();
    final item = ScannedItem(
      fullContent: '{"NAME":"Тестовый объект","GUID":"guid-1"}',
      displayTitle: 'Тестовый объект',
      guid: 'guid-1',
      quantity: 3,
    );

    await DocumentStorageService.saveDocumentItems(
      document: document,
      items: [item],
    );

    final documents = await DocumentStorageService.listDocuments();
    expect(documents, hasLength(1));
    expect(documents.single.name, document.name);
    expect(documents.single.itemCount, 1);

    final loadedItems =
        await DocumentStorageService.loadDocumentItems(document.path);
    expect(loadedItems, hasLength(1));
    expect(loadedItems.single.displayTitle, 'Тестовый объект');
    expect(loadedItems.single.guid, 'guid-1');
    expect(loadedItems.single.quantity, 3);

    await DocumentStorageService.deleteDocument(document.path);
    expect(await DocumentStorageService.listDocuments(), isEmpty);
  });

  testWidgets('shows the local inventory document list', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentListScreen(loadDocuments: () async => []),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Документы инвентаризации'), findsOneWidget);
    expect(find.textContaining('Нет документов инвентаризации'), findsOneWidget);
  });

  testWidgets('long press enables multi-document selection', (tester) async {
    final documents = [
      InventoryDocument(
        name: 'Документ 1',
        path: '/documents/1.json',
        updatedAt: DateTime(2026, 12, 1),
        itemCount: 2,
      ),
      InventoryDocument(
        name: 'Документ 2',
        path: '/documents/2.json',
        updatedAt: DateTime(2026, 12, 2),
        itemCount: 4,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: DocumentListScreen(loadDocuments: () async => documents),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Документ 1'));
    await tester.pumpAndSettle();

    expect(find.text('Выбрано: 1'), findsOneWidget);
    expect(find.byTooltip('Поделиться выбранными документами'), findsOneWidget);

    await tester.tap(find.text('Документ 2'));
    await tester.pumpAndSettle();

    expect(find.text('Выбрано: 2'), findsOneWidget);
  });

}
