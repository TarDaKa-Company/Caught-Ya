import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Long side of uploaded photos (PRD "Photo size").
const uploadLongSide = 1280;

/// Decodes, fixes orientation, shrinks to [uploadLongSide] and re-encodes as
/// JPEG. Pure Dart, so run it off the UI thread with `compute`.
Uint8List prepareForUpload(Uint8List raw) {
  final decoded = img.decodeImage(raw);
  if (decoded == null) throw const FormatException('Not an image');
  var image = img.bakeOrientation(decoded);
  final long = image.width > image.height ? image.width : image.height;
  if (long > uploadLongSide) {
    image = image.width >= image.height
        ? img.copyResize(
            image,
            width: uploadLongSide,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            image,
            height: uploadLongSide,
            interpolation: img.Interpolation.average,
          );
  }
  return img.encodeJpg(image, quality: 80);
}

const _palette = [
  (0x5C, 0xC6, 0xB4),
  (0xF7, 0xB6, 0xC9),
  (0xB9, 0xB2, 0xD8),
  (0xF4, 0xD5, 0x8D),
  (0xB4, 0xE2, 0xDA),
];

/// A labelled test image, used by bots and by debug builds with no camera,
/// so the upload path can be exercised end to end.
Uint8List placeholderPhoto(
  String label, {
  int seed = 0,
  int width = 480,
  int height = 640,
}) {
  final (r, g, b) = _palette[seed.abs() % _palette.length];
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  img.drawRect(
    image,
    x1: 8,
    y1: 8,
    x2: width - 9,
    y2: height - 9,
    color: img.ColorRgb8(34, 31, 43),
    thickness: 8,
  );
  img.fillCircle(
    image,
    x: width ~/ 2,
    y: height ~/ 2 - 40,
    radius: width ~/ 5,
    color: img.ColorRgb8(255, 255, 255),
  );
  img.drawString(
    image,
    label,
    font: img.arial48,
    x: 32,
    y: height - 120,
    color: img.ColorRgb8(34, 31, 43),
  );
  img.drawString(
    image,
    'test photo',
    font: img.arial24,
    x: 32,
    y: height - 60,
    color: img.ColorRgb8(34, 31, 43),
  );
  return img.encodeJpg(image, quality: 80);
}
