import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:truckrequest/core/cities.dart';
import 'package:truckrequest/core/theme.dart';
import 'package:truckrequest/models/models.dart';
import 'package:truckrequest/screens/shipper/post_load_screen.dart';

void main() {
  test('places split back into city and description', () {
    final (city, details) = splitPlace('Harare, GMB depot, gate 3');
    expect(city?.label, 'Harare');
    expect(details, 'GMB depot, gate 3');
    // Typed freely in an older version: keep the text, ask for the city.
    expect(splitPlace('12 Main St, Harare'), (null, '12 Main St, Harare'));
    expect(splitPlace(joinPlace(city!, ' Gate 3, CBD ')), (city, 'Gate 3, CBD'));
    expect(placeCity('12 Main St, Harare'), '12 Main St, Harare');
  });

  Future<void> open(WidgetTester tester, {Load? load}) async {
    tester.view.physicalSize = const Size(360, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(AppTheme.lime),
        home: PostLoadScreen(existingLoad: load),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('nothing is preselected and city and description are required', (tester) async {
    await open(tester);
    expect(find.text('Flatbed'), findsNothing);
    expect(find.text('Select a truck type'), findsOneWidget);
    expect(find.text('Select a country'), findsNWidgets(2));
    expect(find.text('Select the country first'), findsNWidgets(2));

    await tester.ensureVisible(find.text('Post load & collect bids'));
    await tester.tap(find.text('Post load & collect bids'));
    await tester.pumpAndSettle();
    // Hint plus error text.
    expect(find.text('Select a truck type'), findsNWidgets(2));
    expect(find.text('Select a country'), findsNWidgets(4));
    expect(find.textContaining('Describe the place so'), findsNWidgets(2));

    await tester.tap(find.text('Select a country').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Zimbabwe'));
    await tester.pumpAndSettle();

    // Only that country's cities are offered.
    await tester.tap(find.text('Select a city or town').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'lusaka');
    await tester.pump();
    expect(find.textContaining('No city found'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'mutare');
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'Mutare'));
    await tester.pumpAndSettle();
    expect(find.text('Mutare'), findsOneWidget);

    // Changing the country clears the city.
    await tester.tap(find.text('Zimbabwe'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Zambia'));
    await tester.pumpAndSettle();
    expect(find.text('Mutare'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing a load fills in its city and description', (tester) async {
    await open(
      tester,
      load: Load(
        id: 1,
        title: 'Maize',
        cargoType: 'Grain',
        weightKg: '1000',
        requiredTruckType: 'tipper',
        origin: 'Harare, GMB depot, gate 3',
        destination: 'Drop-off location selected',
        originLat: cityByName('Harare')!.lat,
        originLng: cityByName('Harare')!.lng,
        destLat: -20.1,
        destLng: 28.5,
        pickupDate: '2030-01-01',
        status: 'open',
      ),
    );
    expect(find.text('Tipper'), findsOneWidget);
    expect(find.text('Zimbabwe'), findsOneWidget);
    expect(find.text('Harare'), findsOneWidget);
    expect(find.text('GMB depot, gate 3'), findsOneWidget);
    // The city centre isn't shown as a chosen pin; the real pin is.
    expect(find.text('Set on map (optional)'), findsOneWidget);
    expect(find.text('Drop-off set on map'), findsOneWidget);
    expect(find.text('Drop-off location selected'), findsNothing);
    await tester.tap(find.text('Multiple stops'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add stop'));
    await tester.tap(find.text('Add stop'));
    await tester.pumpAndSettle();
    expect(find.text('Drop-off city'), findsNWidgets(2));
    expect(find.text('GMB depot, gate 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
