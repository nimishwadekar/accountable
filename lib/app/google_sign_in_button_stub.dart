import 'package:flutter/material.dart';

Widget buildGoogleSignInButton({
  required VoidCallback onPressed,
  required Future<void> Function() initialize,
  String label = 'Continue with Google',
}) {
  return FilledButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.login),
    label: Text(label),
  );
}
