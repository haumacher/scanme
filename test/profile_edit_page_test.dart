import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/profile/scan_profile.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/ui/profile_edit_page.dart';

void main() {
  testWidgets('offers both sides for the feeder and keeps the choice', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    ScanProfile? saved;
    final profile = ScanProfile(
      id: 'a',
      name: 'Office',
      scanner: EsclScanner('Office', Uri.parse('http://192.168.1.50/eSCL')),
      options: const ScanOptions(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                saved = await Navigator.of(context)
                    .push<ScanProfile>(MaterialPageRoute(builder: (_) => ProfileEditPage(profile: profile))),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // The glass has one side only.
    expect(find.text('Scan both sides'), findsNothing);
    await tester.tap(find.text('Feeder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan both sides'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(saved!.options.source, ScanSource.feeder);
    expect(saved!.options.duplex, isTrue);
    expect(saved!.summary, startsWith('Feeder · both sides · '));
    expect(ScanOptions.fromJson(saved!.options.toJson()).duplex, isTrue);
  });
}
