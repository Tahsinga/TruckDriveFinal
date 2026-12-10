import 'package:flutter_test/flutter_test.dart';
import 'package:truckrequest/core/device_heading.dart';

void main() {
  test('driving: uses the GPS direction of travel', () {
    expect(
      DeviceHeading.directionOfTravel(lat: 0, lng: 0, speed: 10, course: 95),
      95,
    );
  });

  test('slow GPS with no course: bearing between the two fixes', () {
    // About 110 m due east.
    final h = DeviceHeading.directionOfTravel(
      lat: 0, lng: 0.001, speed: 1.5, course: -1, prevLat: 0, prevLng: 0);
    expect(h, closeTo(90, 1));
    // About 110 m due north.
    final n = DeviceHeading.directionOfTravel(
      lat: 0.001, lng: 0, speed: 1.5, course: -1, prevLat: 0, prevLng: 0);
    expect(n, closeTo(0, 1));
  });

  test('standing still: no new direction (the truck keeps its last one)', () {
    expect(
      DeviceHeading.directionOfTravel(
        lat: 0, lng: 0.00005, speed: 0, course: 200, prevLat: 0, prevLng: 0),
      isNull,
    );
  });

  test('own movement turns my truck and the compass is ignored after', () {
    DeviceHeading.fromMovement(lat: 0, lng: 0, speed: 8, course: 180);
    expect(DeviceHeading.heading.value, 180);
  });
}
