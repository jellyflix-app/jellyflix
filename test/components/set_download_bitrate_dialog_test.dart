import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/set_download_bitrate_dialog.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/bitrates.dart';

void main() {
  Future<void> openDialog(
    WidgetTester tester,
    void Function(int?) onResult,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () async {
                    onResult(
                      await showDialog<int>(
                        context: context,
                        builder: (_) => SetDownloadBitrateDialog(
                          downloadBitrate: BitRates().map.keys.first,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('choosing a radio bitrate and saving returns that bitrate', (
    tester,
  ) async {
    int? result;
    await openDialog(tester, (value) => result = value);
    final target = BitRates().map.keys.elementAt(1);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is Radio<int> && widget.value == target,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, target);
  });

  testWidgets('choosing a row and saving returns that bitrate', (tester) async {
    int? result;
    await openDialog(tester, (value) => result = value);
    final target = BitRates().map.keys.elementAt(1);
    await tester.tap(find.text(BitRates().map[target]!));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, target);
  });

  testWidgets('cancelling does not save the selected bitrate', (tester) async {
    int? result = -1;
    await openDialog(tester, (value) => result = value);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
