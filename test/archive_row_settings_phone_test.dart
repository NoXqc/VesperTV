import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/archive_row_settings.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Customize Media Hub on a phone: the five buttons beside a row's name
/// left it ~80 px, a few letters a line (owner photo, 2026-12-26). They go
/// under the name there.
const _source = ArchiveSource(
  manifestUrl: 'https://example.com/manifest.json',
  name: 'Server · Guest 48H 12-26',
  catalogs: [ArchiveCatalog(type: ArchiveType.movie, id: 'a', name: 'A')],
);

class _Rows extends ArchiveService {
  _Rows(super.storage);
  var order = ['Popular', 'Trending', 'A very long row name from an add-on'];
  @override
  Future<void> moveRow(ArchiveType type, String key, int step) async {
    final i = order.indexWhere((id) => key.endsWith(id));
    final j = i + step;
    if (i < 0 || j < 0 || j >= order.length) return;
    order = [...order]
      ..[i] = order[j]
      ..[j] = order[i];
    notifyListeners();
  }

  @override
  List<ArchiveSource> get sources => [_source];
  @override
  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) => [
        for (final id in order)
          ArchiveRow(
              source: _source,
              catalog: ArchiveCatalog(type: type, id: id, name: id),
              items: const [
                ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'One')
              ]),
      ];
}

const _tools = [
  'Pin row',
  'Move up',
  'Move down',
  'Rename row',
  'Show on Home'
];

Future<_Rows> _open(WidgetTester tester, Size size,
    {double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  final service = _Rows(storage);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ArchiveService>.value(value: service),
      Provider<StorageService>.value(value: storage),
    ],
    child: MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () =>
                        showArchiveRowSettings(context, ArchiveType.movie),
                    child: const Text('Open'))))),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return service;
}

void main() {
  for (final (size, scale) in const [
    (Size(440, 956), 1.0),
    (Size(390, 760), 1.3),
    (Size(320, 640), 1.0),
  ]) {
    testWidgets('names read on a ${size.width.toInt()} wide phone, text $scale',
        (tester) async {
      final service = await _open(tester, size, textScale: scale);
      expect(tester.takeException(), isNull);
      for (final name in ['Popular', 'Trending']) {
        final text = tester.getSize(find.text(name));
        expect(text.height, lessThan(24 * scale + 6),
            reason: '$name stays on one line');
      }
      final title = tester.getRect(find.text('Popular'));
      for (final tool in _tools) {
        final button = tester.getRect(find.byTooltip(tool).first);
        expect(button.top, greaterThanOrEqualTo(title.bottom),
            reason: '$tool is under the name');
        expect(button.left, greaterThanOrEqualTo(0));
        expect(button.right, lessThanOrEqualTo(size.width));
      }
      await tester.pumpWidget(const SizedBox());
      service.dispose();
    });
  }

  testWidgets('hide and move work from a phone, nothing selected at first',
      (tester) async {
    final service = await _open(tester, const Size(440, 956));
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<IconButton>(),
        isNull,
        reason: 'fingers have no selector');
    await tester.tap(find.byTooltip('Hide row').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show row'), findsOneWidget);
    await tester.tap(find.byTooltip('Move down').first);
    await tester.pumpAndSettle();
    expect(service.order.first, 'Trending');
    expect(tester.getTopLeft(find.text('Trending')).dy,
        lessThan(tester.getTopLeft(find.text('Popular')).dy));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    service.dispose();
  });

  testWidgets('a TV keeps the buttons beside the name', (tester) async {
    final service = await _open(tester, const Size(960, 540));
    final title = tester.getRect(find.text('Popular'));
    final pin = tester.getRect(find.byTooltip('Pin row').first);
    expect(pin.left, greaterThan(title.right));
    expect(pin.top, lessThan(title.bottom));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    service.dispose();
  });
}
