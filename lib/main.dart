import 'package:flutter/material.dart';

import 'profile/profile_store.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ScanMeApp(store: await ProfileStore.load()));
}

class ScanMeApp extends StatelessWidget {
  const ScanMeApp({super.key, required this.store});

  /// The color of the logo, which the colors of the application are derived from.
  static const brand = Color(0xFF12998C);

  final ProfileStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScanMe',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: brand)),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: brand, brightness: Brightness.dark),
      ),
      home: HomePage(store: store),
    );
  }
}
