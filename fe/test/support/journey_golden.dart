import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const journeyGoldensEnabled = bool.fromEnvironment('DOBAR_GOLDENS');

Future<void> prepareJourneyGolden(
  WidgetTester tester, {
  Size size = const Size(430, 900),
}) async {
  if (!journeyGoldensEnabled) return;

  final previous = GoogleFonts.config.allowRuntimeFetching;
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    GoogleFonts.config.allowRuntimeFetching = previous;
  });
  await tester.runAsync(() async {
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json'))
            as List<dynamic>;
    for (final family in manifest.cast<Map<String, dynamic>>()) {
      if (family['family'] != 'packages/flutter_lucide/lucide' &&
          family['family'] != 'MaterialIcons') {
        continue;
      }
      final loader = FontLoader(family['family'] as String);
      for (final font in family['fonts'] as List<dynamic>) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
  });
}

Future<void> expectJourneyGolden(
  WidgetTester tester,
  Finder surface,
  String file,
) async {
  if (!journeyGoldensEnabled) return;

  await tester.runAsync(() => GoogleFonts.pendingFonts());
  await tester.pump(const Duration(milliseconds: 1200));
  await expectLater(surface, matchesGoldenFile('goldens/$file.png'));
}
