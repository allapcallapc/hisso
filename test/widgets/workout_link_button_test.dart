import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/widgets/workout_link_button.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// Records launched URLs instead of asking the platform.
class _FakeLauncher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  _FakeLauncher({this.succeeds = true});

  final bool succeeds;
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => succeeds;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return succeeds;
  }
}

void main() {
  final realLauncher = UrlLauncherPlatform.instance;
  tearDown(() => UrlLauncherPlatform.instance = realLauncher);

  Future<void> pump(WidgetTester tester, String link) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: WorkoutLinkButton(link: link))),
      );

  testWidgets('is hidden without a link', (tester) async {
    await pump(tester, '');
    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('opens the link in another app', (tester) async {
    final launcher = _FakeLauncher();
    UrlLauncherPlatform.instance = launcher;
    const link = 'https://connect.garmin.com/modern/workout/123';
    await pump(tester, link);

    await tester.tap(find.byTooltip('Open workout link'));
    await tester.pumpAndSettle();

    expect(launcher.launched, [link]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('says so when nothing can open it', (tester) async {
    UrlLauncherPlatform.instance = _FakeLauncher(succeeds: false);
    await pump(tester, 'myapp://workouts/7');

    await tester.tap(find.byTooltip('Open workout link'));
    await tester.pumpAndSettle();

    expect(find.text('Could not open myapp://workouts/7'), findsOneWidget);
  });
}
