import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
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

  testWidgets('lists equipment and adds a set of weights', (tester) async {
    final requests = <http.Request>[];
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    final service = HissoService(
      connection: connection,
      httpClient: MockClient((request) async {
        requests.add(request);
        return request.method == 'POST'
            ? http.Response(jsonEncode(dumbbellsJson), 201)
            : http.Response(jsonEncode([barJson]), 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: EquipmentScreen(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('Bar'), findsOneWidget);
    expect(find.textContaining('plates 25x1, 5x1'), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Dumbbells');
    await tester.tap(find.text('Barbell').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set of weights').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Weights for one (lb)'), '10, 12, 30');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    final post = requests.firstWhere((r) => r.method == 'POST');
    expect(jsonDecode(post.body), {'name': 'Dumbbells', 'kind': 'weights', 'weights': [10.0, 12.0, 30.0]});
  });

  testWidgets('the dialog rejects malformed plates', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: EquipmentDialog())));
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Bar');
    await tester.enterText(find.widgetWithText(TextField, 'Bar weight (lb)'), '45');
    await tester.enterText(find.widgetWithText(TextField, 'Plates (weight x pairs)'), 'lots');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();

    expect(find.textContaining('Plates look like'), findsOneWidget);
  });
}
