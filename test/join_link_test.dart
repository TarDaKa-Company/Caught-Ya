import 'package:caught_ya/game/join_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads a room code from a scanned QR', () {
    expect(codeFromScan('NEWT7'), 'NEWT7');
    expect(codeFromScan('  newt7 '), 'NEWT7');
    expect(codeFromScan('https://caughtya.app/join/NEWT7'), 'NEWT7');
    expect(codeFromScan('https://caughtya.app/join/newt7?ref=qr'), 'NEWT7');
    expect(codeFromScan('http://192.168.1.20:8765/#/join/B5S3N'), 'B5S3N');
    expect(codeFromScan('http://192.168.1.20:8765/?v=3#/join/B5S3N'), 'B5S3N');
    // Not ours.
    expect(codeFromScan('https://example.com/menu'), isNull);
    expect(codeFromScan('WIFI:S:home;T:WPA;P:secret;;'), isNull);
    expect(codeFromScan('https://caughtya.app/join/'), isNull);
    expect(codeFromScan('NEW07'), isNull); // zero isn't in the alphabet
  });

  test('join links round-trip through the scanner', () {
    final web = Uri.parse('http://192.168.1.20:8765/');
    expect(joinLink('NEWT7', webBase: web), 'http://192.168.1.20:8765/#/join/NEWT7');
    expect(codeFromScan(joinLink('NEWT7', webBase: web)), 'NEWT7');
    expect(codeFromScan(joinLink('NEWT7')), 'NEWT7');
  });
}
