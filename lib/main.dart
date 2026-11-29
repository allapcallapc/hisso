import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/connect_screen.dart';
import 'screens/home_screen.dart';
import 'services/backend_connection.dart';
import 'theme/app_colors.dart';

void main() {
  runApp(const HissoApp());
}

class HissoApp extends StatelessWidget {
  const HissoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => BackendConnection()..loadStored(),
      child: MaterialApp(
        title: 'Hisso',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          // Seeded from the logo's rust-red background.
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB4442B)),
          useMaterial3: true,
          scaffoldBackgroundColor: AppColors.background,
        ),
        themeMode: ThemeMode.light,
        home: const _Root(),
      ),
    );
  }
}

/// Gates between [ConnectScreen] and [HomeScreen] on [BackendConnection]'s
/// state - a spinner only for the brief secure-storage read on first
/// launch. Disconnecting rebuilds this back to [ConnectScreen].
class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final connection = context.watch<BackendConnection>();
    if (connection.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return connection.isConnected ? const HomeScreen() : const ConnectScreen();
  }
}
