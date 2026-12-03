import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/status/status_photo_editor.dart';

void main() {
  testWidgets('photo status text responds to drag and two-finger resize', (
    tester,
  ) async {
    final photo = MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWqQAAAAASUVORK5CYII=',
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => Prefs()..locale = 'en',
        child: MaterialApp(
          home: StatusPhotoEditor(
            photo: photo,
            pixelSize: const Size(500, 500),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Holiday');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final overlay = find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == 'Holiday',
    );
    final start = tester.getCenter(overlay);
    final drag = await tester.startGesture(start);
    await drag.moveBy(const Offset(24, -18));
    await drag.moveBy(const Offset(54, -37));
    await drag.up();
    await tester.pump();
    final moved = tester.getCenter(overlay);
    expect(moved.dx, greaterThan(start.dx + 20));
    expect(moved.dy, lessThan(start.dy - 10));

    final fontSize = tester.widget<Text>(overlay).style!.fontSize!;
    final left = await tester.startGesture(moved - const Offset(22, 0));
    final right = await tester.startGesture(moved + const Offset(22, 0));
    await left.moveBy(const Offset(-20, 0));
    await right.moveBy(const Offset(20, 0));
    await left.moveBy(const Offset(-20, 0));
    await right.moveBy(const Offset(20, 0));
    await right.up();
    await left.up();
    await tester.pump();
    expect(
      tester.widget<Text>(overlay).style!.fontSize!,
      greaterThan(fontSize),
    );
  });
}
