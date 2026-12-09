import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/meet/leave_sheet.dart';
import 'package:talkie/ui/theme.dart';

double contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return a >= b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Meet leave sheet uses readable colors in ${brightness.name}', (tester) async {
      final palette = brightness == Brightness.dark ? Palette.dark : Palette.light;
      final prefs = Prefs()..locale = 'en';
      MeetLeaveChoice? choice;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: MaterialApp(
          theme: buildTheme(brightness, bangla: false),
          home: Scaffold(body: Builder(
            builder: (context) => TextButton(
              onPressed: () async { choice = await showMeetLeaveSheet(context); },
              child: const Text('Open sheet'),
            ),
          )),
        ),
      ));
      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();

      final surface = tester.widget<BottomSheet>(find.byType(BottomSheet)).backgroundColor!;
      final title = tester.widget<Text>(find.text('Leave meeting?')).style!.color!;
      expect(surface, palette.surface);
      expect(contrast(title, surface), greaterThanOrEqualTo(4.5));
      final note = tester.widget<Text>(find.textContaining('You can just leave the call').first).style!.color!;
      expect(contrast(note, surface), greaterThanOrEqualTo(4.5));
      for (final label in ['Just leave the meeting', 'End meeting for everyone']) {
        final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, label));
        expect(contrast(tile.textColor!, tile.tileColor!), greaterThanOrEqualTo(4.5));
        expect(tile.iconColor, tile.textColor);
      }

      await tester.tap(find.text('End meeting for everyone'));
      await tester.pumpAndSettle();
      expect(find.text('End meeting for everyone?'), findsOneWidget);
      expect(choice, isNull);
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Just leave the meeting'));
      await tester.pumpAndSettle();
      expect(choice, MeetLeaveChoice.leave);
    });
  }
}
