// La app con la pantalla a 0×0: así llega el primer fotograma en algunos
// arranques (en un Pixel 9a con Android 17, cuando las preferencias se leen
// en 3 ms, runApp va antes de que Android diga el tamaño). Con el Old Border,
// la caja de la tierra doble de la barra entraba en un bucle sin fin y la app
// se quedaba en la pantalla de carga comiendo memoria (1,9 GB).
//
// Cada caso tiene un tiempo máximo: si algo vuelve a no acabar, el test falla
// en vez de colgarse (aunque, si no acaba nunca, puede llenar la memoria del
// PC antes: si pasa, matar flutter_tester).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtglifecounter/app_settings.dart';
import 'package:mtglifecounter/game_state.dart';
import 'package:mtglifecounter/look.dart';
import 'package:mtglifecounter/main.dart';
import 'package:mtglifecounter/round_timer.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  useGoogleFonts = false;

  for (final (name, theme, variant) in [
    ('Original', AppTheme.original, null),
    ('Cristal', AppTheme.modern, ModernVariant.glass),
    ('Tarjetas', AppTheme.modern, ModernVariant.cards),
    ('Old Border', AppTheme.classic, null),
  ]) {
    testWidgets('arranca con la pantalla a 0×0 ($name)', (tester) async {
      SharedPreferences.setMockInitialValues({'welcomeDone': true});
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings(prefs)..theme = theme;
      if (variant != null) settings.modernVariant = variant;
      final game = GameState();
      final timer = RoundTimer(prefs);
      tester.view.physicalSize = Size.zero;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MyApp(
          settings: settings,
          game: game,
          storage: GameStorage(prefs, game),
          timer: timer,
        ),
      );
      await tester.pump();
      // Luego llega el tamaño de verdad y se dibuja normal.
      tester.view.physicalSize = const Size(1080, 2424);
      tester.view.devicePixelRatio = 2.625;
      await tester.pump();
      expect(find.text('20'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      timer.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));
  }
}
