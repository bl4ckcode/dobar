import 'package:barz/features/location/data/datasources/location_datasource.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

class _DeniedLocation extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => false;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
}

void main() {
  test(
    'disabling the debug fixture uses platform service and permission',
    () async {
      final original = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _DeniedLocation();
      addTearDown(() => GeolocatorPlatform.instance = original);
      final source = LocationDatasourceImpl(
        dio: Dio(),
        useDebugLocation: false,
      );
      expect(await source.checkLocationService(), isFalse);
      expect(await source.checkLocationPermission(), isFalse);
    },
  );
  test('debug location and tracking use the same fixed coordinates', () async {
    final source = LocationDatasourceImpl(dio: Dio());
    expect(await source.checkLocationService(), isTrue);
    expect(await source.checkLocationPermission(), isTrue);
    final fix = await source.getCurrentLocation();
    final tracked = await source.getLocationStream().first;
    expect(fix.latitude, -19.9395582);
    expect(fix.longitude, -43.9356845);
    expect(tracked.latitude, fix.latitude);
    expect(tracked.longitude, fix.longitude);
  });
}
