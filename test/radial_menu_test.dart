import 'package:class_notes/radial_menu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('radialHit picks buttons clockwise from the top', () {
    expect(radialHit(const Offset(0, -80), 8), 0); // up
    expect(radialHit(const Offset(80, 0), 8), 2); // right
    expect(radialHit(const Offset(0, 80), 8), 4); // down
    expect(radialHit(const Offset(-80, 0), 8), 6); // left
    expect(radialHit(const Offset(-60, -60), 8), 7); // up-left
    expect(radialHit(const Offset(-5, -300), 8), 0); // far out still counts
  });

  test('radialHit ignores the middle', () {
    expect(radialHit(const Offset(10, 10), 8), isNull);
    expect(radialHit(const Offset(80, 0), 0), isNull);
  });

  test('radialOutside only far past the ring', () {
    expect(radialOutside(const Offset(0, 100)), isFalse);
    expect(radialOutside(const Offset(0, 200)), isTrue);
  });
}
