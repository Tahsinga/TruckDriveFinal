import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:truckrequest/core/id_number.dart';
import 'package:truckrequest/core/theme.dart';
import 'package:truckrequest/screens/verify/verify_hub_screen.dart';

TextEditingValue _type(ZimIdFormatter f, String text, {String old = ''}) => f.formatEditUpdate(
      TextEditingValue(text: old, selection: TextSelection.collapsed(offset: old.length)),
      TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)),
    );

void main() {
  group('ID number format', () {
    final zim = ZimIdFormatter(active: () => true);

    test('becomes 58-2007337V67 however it is typed', () {
      for (final typed in ['582007337v67', '58 2007337 V 67', '58-2007337V67', '58-2007337 V 67 CIT M']) {
        expect(_type(zim, typed).text, '58-2007337V67', reason: typed);
      }
      expect(zimIdPattern.hasMatch('58-2007337V67'), isTrue);
      expect(zimIdPattern.hasMatch('63-123456A12'), isTrue);
      expect(zimIdPattern.hasMatch('58-2007337 V 67'), isFalse);
    });

    test('adds the dash as soon as the third character is typed', () {
      expect(_type(zim, '58').text, '58');
      expect(_type(zim, '582', old: '58').text, '58-2');
      expect(_type(zim, '58-', old: '58').text, '58');
    });

    test('keeps the cursor where it was in the middle', () {
      final v = zim.formatEditUpdate(
        const TextEditingValue(text: '58-2007337V67'),
        const TextEditingValue(text: '58-20x07337V67', selection: TextSelection.collapsed(offset: 6)),
      );
      expect(v.text, '58-20X07337V6'); // 12 characters at most
      expect(v.selection.end, 6);
    });

    test('leaves other countries alone', () {
      final other = ZimIdFormatter(active: () => false);
      expect(_type(other, '8001015009087').text, '8001015009087');
      expect(isZimbabwe(''), isTrue);
      expect(isZimbabwe('Zimbabwe'), isTrue);
      expect(isZimbabwe('South Africa'), isFalse);
    });
  });

  for (final isDriver in [true, false]) {
    for (final size in const [Size(320, 568), Size(360, 640)]) {
      testWidgets('get ready message fits (driver: $isDriver, ${size.width.toInt()}x${size.height.toInt()})',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.dark(AppTheme.lime),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(
                child: TextButton(onPressed: () => showGetReady(c, isDriver: isDriver), child: const Text('go')),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(find.text('Your account isn\'t verified yet'), findsOneWidget);
        expect(find.textContaining(zimIdExample), findsOneWidget);
        expect(find.text('Your driver\'s licence'), isDriver ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(find.text('I\'m ready'), 100, scrollable: find.byType(Scrollable).last);
        await tester.tap(find.text('I\'m ready'));
        await tester.pumpAndSettle();
        expect(find.text('Your account isn\'t verified yet'), findsNothing);
      });
    }
  }
}
