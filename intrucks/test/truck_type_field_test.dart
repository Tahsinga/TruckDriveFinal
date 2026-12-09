import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:truckrequest/core/theme.dart';
import 'package:truckrequest/widgets/truck_type_field.dart';

void main() {
  testWidgets('search and pick a truck type', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var value = '';
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: AppTheme.darkBg),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => TruckTypeField(
            label: 'Truck type required',
            value: value,
            onChanged: (t) => setState(() => value = t),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Select a truck type'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.textContaining('No truck type found'), findsOneWidget);

    // Found by what it carries, not only by its name.
    await tester.enterText(find.byType(TextField), 'cows');
    await tester.pump();
    expect(find.byType(ListTile), findsOneWidget);

    // Still fits with the keyboard open.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Livestock / Cattle truck'));
    await tester.pumpAndSettle();

    expect(value, 'livestock');
    expect(find.text('Livestock / Cattle truck'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
