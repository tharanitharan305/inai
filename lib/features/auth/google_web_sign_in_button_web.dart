import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart';

Widget buildGoogleWebSignInButton() {
  return renderButton(
    configuration: GSIButtonConfiguration(
      minimumWidth: 280,
      size: GSIButtonSize.large,
      text: GSIButtonText.continueWith,
      theme: GSIButtonTheme.filledBlue,
    ),
  );
}
