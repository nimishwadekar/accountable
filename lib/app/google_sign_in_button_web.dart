import 'package:flutter/material.dart';
import 'package:google_identity_services_web/id.dart' as gis;
import 'package:web/web.dart' as web;

Widget buildGoogleSignInButton({
  required VoidCallback onPressed,
  required Future<void> Function() initialize,
  String label = 'Continue with Google',
}) => _GoogleSignInButton(initialize: initialize);

class _GoogleSignInButton extends StatefulWidget {
  const _GoogleSignInButton({required this.initialize});

  final Future<void> Function() initialize;

  @override
  State<_GoogleSignInButton> createState() => _GoogleSignInButtonState();
}

class _GoogleSignInButtonState extends State<_GoogleSignInButton> {
  late Future<void> _initialization = widget.initialize();

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _initialization,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Text('Preparing Google sign-in…');
      }
      if (snapshot.hasError) {
        return OutlinedButton(
          onPressed: () =>
              setState(() => _initialization = widget.initialize()),
          child: const Text('Retry loading Google sign-in'),
        );
      }
      // Google requires its own button for interactive web sign-in. Calling
      // prompt() again would still be subject to One Tap suppression.
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.clamp(0.0, 250.0).toDouble();
          return Center(
            child: SizedBox(
              height: 44,
              width: width,
              child: HtmlElementView.fromTagName(
                tagName: 'div',
                onElementCreated: (element) {
                  gis.id.renderButton(
                    element as web.HTMLElement,
                    gis.GsiButtonConfiguration(
                      type: gis.ButtonType.standard,
                      theme: gis.ButtonTheme.outline,
                      size: gis.ButtonSize.large,
                      width: width,
                    ),
                  );
                },
              ),
            ),
          );
        },
      );
    },
  );
}
