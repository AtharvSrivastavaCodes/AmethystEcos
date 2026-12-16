import 'dart:io';

import 'app_repository_web.dart'
    if (dart.library.io) 'app_repository_io.dart'
    as impl;
import 'repository_types.dart';

export 'repository_types.dart';

/// Opens the platform repository: SQLite on native targets, an in-memory
/// preview store on the web.
Future<AppRepository> openAppRepository({Directory? directory}) =>
    impl.openAppRepository(directory: directory);
