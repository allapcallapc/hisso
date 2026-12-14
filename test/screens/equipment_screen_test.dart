import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/screens/equipment_screen.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

void main() {
  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
  });

  Future<HissoService> serviceWith(List<http.Request> requests) async {
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    return HissoService(
      connection: connection,
      httpClient: MockClient((request) async {
        requests.add(request);
        return switch (request.method) {
          'POST' => http.Response(jsonEncode(plateJson(40, 2.5, count: 4)), 201),
          'DELETE' => http.Response('', 204),
          _ => http.Response(jsonEncode([...equipmentJson, plateJson(41, 2.5, count: 4, fits: [1])]), 200),
        };
      }),
    );
  }

  testWidgets('lists handles, plates and dumbbells, and adds a plate that fits one handle', (tester) async {
    final requests = <http.Request>[];
    final service = await serviceWith(requests);
    await tester.pumpWidget(MaterialApp(home: EquipmentScreen(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('HANDLES'), findsOneWidget);
    expect(find.text('Bar · 28 lb'), findsOneWidget);
    expect(find.text('25 lb'), findsOneWidget);
    expect(find.text('Bar only'), findsOneWidget);
    expect(find.text('FIXED DUMBBELLS'), findsOneWidget);
    expect(find.text('× 2'), findsWidgets);

    await tester.tap(find.byKey(const Key('add-equipment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-plate')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('equipment-weight')), '2.5');
    await tester.enterText(find.byKey(const Key('equipment-count')), '4');
    await tester.tap(find.byKey(const Key('fits-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('equipment-save')));
    await tester.pumpAndSettle();

    final post = requests.firstWhere((r) => r.method == 'POST');
    expect(jsonDecode(post.body), {'kind': 'plate', 'weight': 2.5, 'count': 4, 'fits': [1]});
  });

  testWidgets('tapping a row edits it, and can delete it', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final requests = <http.Request>[];
    final service = await serviceWith(requests);
    await tester.pumpWidget(MaterialApp(home: EquipmentScreen(service: service)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('equipment-9')));
    await tester.pumpAndSettle();
    expect(find.text('Edit fixed dumbbell'), findsOneWidget);
    await tester.tap(find.byKey(const Key('equipment-delete')));
    await tester.pumpAndSettle();
    // Asks first.
    expect(find.text('Delete 30 lb fixed dumbbell?'), findsOneWidget);
    expect(requests.map((r) => r.method), isNot(contains('DELETE')));
    await tester.tap(find.byKey(const Key('equipment-delete-confirm')));
    await tester.pumpAndSettle();
    expect(requests.map((r) => '${r.method} ${r.url.path}'), contains('DELETE /equipment/9'));
  });

  testWidgets('the dialog needs a handle name, a weight and a count', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: EquipmentDialog(kind: ItemKind.handle))));
    await tester.tap(find.byKey(const Key('equipment-save')));
    await tester.pump();
    expect(find.text('Give it a name.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('equipment-name')), 'Barbell');
    await tester.tap(find.byKey(const Key('equipment-save')));
    await tester.pump();
    expect(find.text('Enter its weight in lb.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('equipment-weight')), '17');
    await tester.enterText(find.byKey(const Key('equipment-count')), '0');
    await tester.tap(find.byKey(const Key('equipment-save')));
    await tester.pump();
    expect(find.text('How many: 1 to 50.'), findsOneWidget);
  });
}
