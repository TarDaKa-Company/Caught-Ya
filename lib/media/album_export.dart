import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:share_plus/share_plus.dart';

import '../app/theme.dart';

/// Album export (R14): one JPEG card per photo plus a cover, drawn with the
/// app's fonts and colours, then handed to the share sheet (phones, and
/// browsers that can share files) or downloaded as a zip (desktop browsers).

const cardWidth = 1080;
const cardHeight = 1500;

class CardText {
  const CardText({
    required this.prompt,
    this.answer,
    required this.byline,
    this.badge,
  });

  final String prompt;
  final String? answer;
  final String byline;

  /// e.g. "Photo of the Night".
  final String? badge;
}

class CoverLine {
  const CoverLine(this.title, this.names);
  final String title;
  final String names;
}

/// Waits for the card fonts. If they can't load (offline), cards still
/// render with the default font rather than failing the export.
Future<void> _fontsReady() async {
  try {
    await GoogleFonts.pendingFonts([
      GoogleFonts.lilitaOne(),
      GoogleFonts.nunito(fontWeight: FontWeight.w700),
      GoogleFonts.nunito(fontWeight: FontWeight.w900),
    ]);
  } catch (e) {
    debugPrint('Album export: fonts unavailable, using defaults ($e)');
  }
}

ui.Paragraph _paragraph(
  String text, {
  required TextStyle style,
  required double width,
  int maxLines = 3,
  TextAlign align = TextAlign.left,
}) {
  final b =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textAlign: align,
            maxLines: maxLines,
            ellipsis: '…',
          ),
        )
        ..pushStyle(style.getTextStyle())
        ..addText(text);
  return b.build()..layout(ui.ParagraphConstraints(width: width));
}

void _frame(ui.Canvas c) {
  c.drawRect(const Rect.fromLTWH(0, 0, 1080, 1500), Paint()..color = CY.bg);
  final card = RRect.fromLTRBR(40, 40, 1040, 1460, const Radius.circular(36));
  c.drawRRect(card.shift(const Offset(0, 12)), Paint()..color = CY.ink);
  c.drawRRect(card, Paint()..color = CY.card);
  c.drawRRect(
    card,
    Paint()
      ..color = CY.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8,
  );
}

void _brand(ui.Canvas c) {
  final p = _paragraph(
    'Caught Ya!',
    style: GoogleFonts.lilitaOne(fontSize: 44, color: CY.tealDark),
    width: 260,
    maxLines: 1,
    align: TextAlign.right,
  );
  c.drawParagraph(p, Offset(1000 - 260, 1460 - 40 - p.height));
}

Future<Uint8List> _toJpeg(ui.Picture picture) async {
  final image = await picture.toImage(cardWidth, cardHeight);
  final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return compute(_encodeJpeg, rgba!.buffer.asUint8List());
}

Uint8List _encodeJpeg(Uint8List rgba) {
  final image = img.Image.fromBytes(
    width: cardWidth,
    height: cardHeight,
    bytes: rgba.buffer,
    numChannels: 4,
  );
  return img.encodeJpg(image, quality: 85);
}

/// A photo card: the photo (cover-fit), then prompt, answer and byline.
Future<Uint8List> renderPhotoCard(Uint8List photo, CardText text) async {
  await _fontsReady();
  final codec = await ui.instantiateImageCodec(photo);
  final source = (await codec.getNextFrame()).image;

  final recorder = ui.PictureRecorder();
  final c = ui.Canvas(recorder);
  _frame(c);

  // Photo area, cover-fit and rounded.
  const area = Rect.fromLTWH(80, 80, 920, 1000);
  final fitted = applyBoxFit(
    BoxFit.cover,
    Size(source.width.toDouble(), source.height.toDouble()),
    area.size,
  );
  final src = Alignment.center.inscribe(
    fitted.source,
    Offset.zero & fitted.source,
  );
  c.save();
  c.clipRRect(RRect.fromRectAndRadius(area, const Radius.circular(24)));
  c.drawImageRect(
    source,
    src,
    area,
    Paint()..filterQuality = FilterQuality.high,
  );
  c.restore();
  source.dispose();

  if (text.badge != null) {
    final badge = _paragraph(
      text.badge!.toUpperCase(),
      style: GoogleFonts.nunito(
        fontSize: 30,
        fontWeight: FontWeight.w900,
        color: CY.ink,
        letterSpacing: 2,
      ),
      width: 800,
      maxLines: 1,
    );
    final w = badge.longestLine + 48;
    final pill = RRect.fromLTRBR(
      110,
      110,
      110 + w,
      110 + badge.height + 24,
      const Radius.circular(999),
    );
    c.drawRRect(pill, Paint()..color = CY.pink);
    c.drawRRect(
      pill,
      Paint()
        ..color = CY.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    c.drawParagraph(badge, const Offset(134, 122));
  }

  var y = 1110.0;
  final prompt = _paragraph(
    text.prompt,
    style: GoogleFonts.nunito(
      fontSize: 34,
      fontWeight: FontWeight.w700,
      color: CY.inkSoft,
    ),
    width: 920,
    maxLines: 2,
  );
  c.drawParagraph(prompt, Offset(80, y));
  y += prompt.height + 12;

  if (text.answer != null) {
    final answer = _paragraph(
      '“${text.answer}”',
      style: GoogleFonts.nunito(
        fontSize: 44,
        fontWeight: FontWeight.w900,
        color: CY.ink,
      ),
      width: 920,
      maxLines: 2,
    );
    c.drawParagraph(answer, Offset(80, y));
    y += answer.height + 12;
  }

  final byline = _paragraph(
    text.byline,
    style: GoogleFonts.nunito(
      fontSize: 30,
      fontWeight: FontWeight.w700,
      color: CY.inkMuted,
    ),
    width: 620, // stops short of the brand mark at x 740
    maxLines: 2,
  );
  c.drawParagraph(byline, Offset(80, 1460 - 40 - byline.height));
  _brand(c);

  return _toJpeg(recorder.endRecording());
}

/// The album cover: game name, date, and the session's titles.
Future<Uint8List> renderCover({
  required String subtitle,
  required List<CoverLine> lines,
}) async {
  await _fontsReady();
  final recorder = ui.PictureRecorder();
  final c = ui.Canvas(recorder);
  _frame(c);

  final title = _paragraph(
    'Caught\nYa!',
    style: GoogleFonts.lilitaOne(fontSize: 200, color: CY.ink, height: 0.95),
    width: 920,
    maxLines: 2,
  );
  c.drawParagraph(title, const Offset(80, 90));
  var y = 90 + title.height + 10;

  final sub = _paragraph(
    subtitle,
    style: GoogleFonts.nunito(
      fontSize: 36,
      fontWeight: FontWeight.w700,
      color: CY.inkSoft,
    ),
    width: 920,
    maxLines: 2,
  );
  c.drawParagraph(sub, Offset(80, y));
  y += sub.height + 50;

  for (final line in lines) {
    final label = _paragraph(
      line.title.toUpperCase(),
      style: GoogleFonts.nunito(
        fontSize: 28,
        fontWeight: FontWeight.w900,
        color: CY.tealDark,
        letterSpacing: 2,
      ),
      width: 920,
      maxLines: 1,
    );
    final names = _paragraph(
      line.names,
      style: GoogleFonts.nunito(
        fontSize: 52,
        fontWeight: FontWeight.w900,
        color: CY.ink,
      ),
      width: 920,
      maxLines: 1,
    );
    if (y + label.height + names.height > 1360) break;
    c.drawParagraph(label, Offset(80, y));
    y += label.height + 2;
    c.drawParagraph(names, Offset(80, y));
    y += names.height + 28;
  }
  _brand(c);
  return _toJpeg(recorder.endRecording());
}

enum AlbumSaveResult { shared, dismissed, downloaded }

/// Hands the cards to the share sheet. Where the browser can't share files,
/// downloads them as one zip instead of a burst of separate downloads.
Future<AlbumSaveResult> shareAlbum(
  List<(String name, Uint8List jpeg)> cards, {
  required String zipName,
}) async {
  final files = [
    for (final (name, bytes) in cards)
      XFile.fromData(bytes, name: name, mimeType: 'image/jpeg'),
  ];
  try {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: files,
        fileNameOverrides: [for (final (name, _) in cards) name],
        title: 'Caught Ya! album',
        // Off here so desktop browsers get one zip, not a download per card.
        downloadFallbackEnabled: false,
      ),
    );
    return result.status == ShareResultStatus.dismissed
        ? AlbumSaveResult.dismissed
        : AlbumSaveResult.shared;
  } catch (_) {
    if (!kIsWeb) rethrow;
  }

  final archive = Archive();
  for (final (name, bytes) in cards) {
    archive.addFile(ArchiveFile.bytes(name, bytes));
  }
  final zip = Uint8List.fromList(ZipEncoder().encode(archive));
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(zip, name: zipName, mimeType: 'application/zip')],
      fileNameOverrides: [zipName],
      downloadFallbackEnabled: true,
    ),
  );
  return AlbumSaveResult.downloaded;
}
