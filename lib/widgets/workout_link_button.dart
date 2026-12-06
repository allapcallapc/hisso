import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a workout's `link` - any URL, so any app: e.g. the same workout in
/// Garmin Connect (`https://connect.garmin.com/modern/workout/<id>`, which
/// opens the Garmin app if it claims those links, the site otherwise) or an
/// app's own scheme (myapp://...). Hidden when the workout has no link.
class WorkoutLinkButton extends StatelessWidget {
  const WorkoutLinkButton({super.key, required this.link});

  final String link;

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.tryParse(link);
    var opened = false;
    try {
      opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // No app handles it (or the platform refused) - reported below.
    }
    if (!opened) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open $link')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (link.isEmpty) return const SizedBox.shrink();
    return IconButton(
      icon: const Icon(Icons.open_in_new),
      tooltip: 'Open workout link',
      onPressed: () => _open(context),
    );
  }
}
