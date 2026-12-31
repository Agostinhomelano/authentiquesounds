import '../device.dart';
import 'shelf.dart';

Future<Shelf> openShelf(Device device) async =>
    FolderShelf(await device.folder());
