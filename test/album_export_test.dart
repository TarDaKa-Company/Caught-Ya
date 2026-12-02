import 'dart:io';

import 'package:caught_ya/media/album_export.dart';
import 'package:caught_ya/media/photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('photo cards and the cover render as 1080×1500 JPEGs', (tester) async {
    await tester.runAsync(() async {
      final card = await renderPhotoCard(
        placeholderPhoto('Mei', width: 600, height: 900),
        const CardText(
          prompt: 'What is your most useless talent?',
          answer: 'i can whistle with my mouth closed',
          byline: 'Mei, snapped by Jordan · answer by Priya · round 3',
          badge: 'Photo of the Night',
        ),
      );
      final cover = await renderCover(
        subtitle: '19 Nov 2026 · 4 players · 9 photos',
        lines: const [CoverLine('Champion', 'Jordan'), CoverLine('Ghost', 'Mei & Sam')],
      );

      for (final (name, bytes) in [('card', card), ('cover', cover)]) {
        final decoded = img.decodeJpg(bytes)!;
        expect((decoded.width, decoded.height), (cardWidth, cardHeight), reason: name);
        // Kept for a visual check; text renders as boxes without real fonts.
        File('build/test_album_$name.jpg')
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
      }
    });
  });
}
