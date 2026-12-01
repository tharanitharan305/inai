import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'app/app_config.dart';
import 'app/inai_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kIsWeb && inaiWebClientId.isNotEmpty) {
    await GoogleSignIn.instance.initialize(clientId: inaiWebClientId);
  }

  await Firebridge.initialize(
    enableLogging: kDebugMode,
    webClientId: kIsWeb
        ? null
        : inaiWebClientId.isEmpty
        ? null
        : inaiWebClientId,
    defaultRegion: 'nam5',
  );

  runApp(const InaiApp());
}
