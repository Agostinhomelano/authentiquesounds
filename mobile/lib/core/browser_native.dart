import 'device.dart';

/// Réservé au navigateur : Android répond par DevicePlugin.kt.
Future<int> browserSpace() => throw UnsupportedError('navigateur');
Stream<Network> browserNetwork() => throw UnsupportedError('navigateur');
