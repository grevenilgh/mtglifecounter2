import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mtglifecounter/round_timer.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Los avisos de Companion que sirven: lo demás que manda no toca el reloj.
enum CompanionEventKind {
  /// «Evento empezado»: el torneo está abierto.
  eventStarted('event_started'),

  /// «Ronda iniciada»: la ronda está en marcha.
  roundStarted('round_started'),

  /// «Ronda completada»: el organizador cerró la ronda.
  roundCompleted('round_completed'),

  /// «Resultado enviado»: se ha acabado tu partida (llega antes que el
  /// «Ronda completada» de todos).
  matchResult('match_result'),

  /// «Event Ended»: se acabó el torneo. Llega justo después del último
  /// «Ronda completada» (visto en un torneo de prueba con emuladores).
  eventEnded('event_ended'),

  /// El reloj de Companion leído en su pantalla, en marcha, con lo que le
  /// quedaba ([CompanionEvent.left]).
  screenClock('screen_clock');

  const CompanionEventKind(this.wire);

  /// Como lo apunta el servicio de Android (CompanionListener.kt).
  final String wire;

  static CompanionEventKind? fromWire(String? wire) =>
      values.where((k) => k.wire == wire).firstOrNull;
}

/// Un aviso de Companion, con la hora a la que llegó.
@immutable
class CompanionEvent {
  const CompanionEvent(this.kind, this.at, {this.left});

  final CompanionEventKind kind;
  final DateTime at;

  /// En [CompanionEventKind.screenClock], lo que le quedaba en [at].
  final Duration? left;
}

/// Lo que hace falta de Android: el servicio que lee los avisos de Companion
/// (`CompanionListener.kt`) y el acceso a notificaciones. En los tests se
/// cambia por uno de mentira.
abstract class CompanionBridge {
  /// Enciende o apaga el servicio.
  Future<void> setEnabled(bool enabled);

  /// Si Android le ha dado a la app el acceso a notificaciones.
  Future<bool> hasAccess();

  /// Abre la pantalla de Android donde se da el acceso.
  Future<void> openAccess();

  /// Enciende o apaga la lectura de la pantalla de Companion
  /// (`CompanionScreenService.kt`).
  Future<void> setScreenEnabled(bool enabled);

  /// Si el servicio que lee la pantalla está activado en Accesibilidad.
  Future<bool> hasScreenAccess();

  /// Abre la pantalla de Accesibilidad de Android donde se activa.
  Future<void> openScreenAccess();

  /// Si Android no le aplica el ahorro de batería a la app. Con él, los
  /// avisos de Companion pueden llegar minutos tarde (visto en un Xiaomi).
  Future<bool> batteryExempt();

  /// Pide a Android quitarle el ahorro de batería a la app (pregunta él).
  Future<void> askBatteryExempt();

  /// Si es un Xiaomi (o Redmi, Poco), que además pide «Inicio automático».
  Future<bool> isXiaomi();

  /// Abre «Inicio automático» de Xiaomi (o la información de la app).
  Future<void> openAutostart();

  /// Abre la información de la app, donde se permiten los ajustes
  /// restringidos (Android 13+ los pide a las apps instaladas con un APK).
  Future<void> openAppInfo();

  /// Los avisos apuntados (los del último día).
  Future<List<CompanionEvent>> events();

  /// TRAZAS PROVISIONALES: apunta [ev] en el registro de diagnóstico del
  /// móvil (`companion_debug.jsonl`), para analizar un torneo.
  Future<void> log(String ev, Map<String, Object?> data);

  /// «Guardar trazas» (modo pruebas): enciende o apaga lo que el servicio
  /// apunta de Companion. Apagado, borra lo apuntado.
  Future<void> setTracesEnabled(bool enabled);

  /// Junta las trazas en un zip (con los nombres de los jugadores tapados) y
  /// abre el menú de compartir de Android. Devuelve si se ha podido.
  Future<bool> shareTraces();

  /// Se llama cuando el servicio apunta un aviso nuevo (con la app abierta).
  set onChanged(VoidCallback? callback);
}

/// El [CompanionBridge] de verdad, por el canal `mtglifecounter/companion`
/// de `MainActivity.kt`.
class AndroidCompanionBridge implements CompanionBridge {
  AndroidCompanionBridge() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _onChanged?.call();
    });
  }

  static const _channel = MethodChannel('mtglifecounter/companion');
  VoidCallback? _onChanged;

  @override
  set onChanged(VoidCallback? callback) => _onChanged = callback;

  @override
  Future<void> setEnabled(bool enabled) =>
      _call<void>('setEnabled', enabled);

  @override
  Future<bool> hasAccess() async =>
      await _call<bool>('hasAccess') ?? false;

  @override
  Future<void> openAccess() => _call<void>('openAccess');

  @override
  Future<void> setScreenEnabled(bool enabled) =>
      _call<void>('setScreenEnabled', enabled);

  @override
  Future<bool> hasScreenAccess() async =>
      await _call<bool>('hasScreenAccess') ?? false;

  @override
  Future<void> openScreenAccess() => _call<void>('openScreenAccess');

  @override
  Future<bool> batteryExempt() async =>
      await _call<bool>('batteryExempt') ?? true;

  @override
  Future<void> askBatteryExempt() => _call<void>('askBatteryExempt');

  @override
  Future<bool> isXiaomi() async => await _call<bool>('isXiaomi') ?? false;

  @override
  Future<void> openAutostart() => _call<void>('openAutostart');

  @override
  Future<void> openAppInfo() => _call<void>('openAppInfo');

  @override
  Future<void> log(String ev, Map<String, Object?> data) =>
      _call<void>('log', {'ev': ev, 'data': data});

  @override
  Future<void> setTracesEnabled(bool enabled) =>
      _call<void>('setTracesEnabled', enabled);

  @override
  Future<bool> shareTraces() async =>
      await _call<bool>('shareTraces') ?? false;

  @override
  Future<List<CompanionEvent>> events() async {
    final raw = await _call<List<Object?>>('events') ?? const [];
    return [
      for (final item in raw.whereType<Map<Object?, Object?>>())
        if (CompanionEventKind.fromWire(item['kind'] as String?)
            case final kind?)
          if (item['at'] case final int at)
            CompanionEvent(
              kind,
              DateTime.fromMillisecondsSinceEpoch(at),
              left: switch (item['left']) {
                final int ms => Duration(milliseconds: ms),
                _ => null,
              },
            ),
    ];
  }

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// «Eventos de Companion» (beta, solo en Android): el reloj de ronda sigue los
/// avisos de la app Companion de Wizards.
///
/// Companion no dice cuánto queda, ni la mesa ni el rival: solo avisa al
/// empezar el evento y al empezar y acabar cada ronda. Con eso:
///
/// * Con cualquiera de esos avisos se engancha al evento (si se perdió
///   «Evento empezado», con la primera ronda).
/// * «Ronda iniciada» reinicia el reloj a lo de por defecto de Ajustes y lo
///   pone en marcha desde la hora del aviso: si la app se abre tarde, ya ha
///   corrido ese rato. El de ajedrez solo se reinicia: lo arranca la primera
///   pulsación.
/// * «Resultado enviado» (se acabó tu partida) y «Ronda completada» lo paran.
/// * Con el permiso de accesibilidad (opcional), cada vez que la pantalla de
///   Companion enseña su reloj en marcha, el de la app se pone en hora con
///   él ([RoundTimer.follow]). Es el reloj oficial: en un torneo de tienda el
///   organizador lo arrancó hasta 14 minutos después del aviso de la ronda.
///   Con la ronda acabada ([roundOver]) el de Companion sigue corriendo para
///   las demás mesas: solo cuenta si es de una ronda nueva (al menos
///   [newRoundMargin] por encima de lo que se quedó el de la app).
/// * De su reloj se deduce lo que duran las rondas del torneo
///   ([learnedLength]), y cada «Ronda iniciada» usa eso en vez de lo de
///   Ajustes.
/// * «Event Ended» suelta el evento (el reloj se queda como lo dejó la última
///   ronda, parado). Si ese aviso no llega, se suelta solo a las [idleLimit]
///   sin avisos.
///
/// Desde la hoja del reloj se puede soltar ([attached] = false): hasta que
/// acabe ese evento no toca el reloj.
///
/// Con Companion abierta a veces no manda el aviso (en el torneo de prueba
/// con emuladores, abierta en su inicio no avisó y en la pantalla de la
/// partida sí): esa ronda no llega, y sin la pantalla el reloj se arranca a
/// mano.
class CompanionLink extends ChangeNotifier {
  CompanionLink(
    this._prefs,
    this._timer, {
    bool enabled = false,
    bool traces = false,
    CompanionBridge? bridge,
    DateTime Function()? clock,
  }) : bridge = bridge ?? AndroidCompanionBridge(),
       _clock = clock ?? DateTime.now,
       _enabled = enabled,
       _traces = traces {
    this.bridge.setTracesEnabled(traces);
    // La lectura de la pantalla va con el mismo interruptor: funciona si
    // además se da el permiso de accesibilidad.
    this.bridge.setScreenEnabled(enabled);
    _lastSeen = _date(_prefs.getInt(_kLastSeen));
    _lastEvent = _date(_prefs.getInt(_kLastEvent));
    _detached = _prefs.getBool(_kDetached) ?? false;
    _roundOver = _prefs.getBool(_kRoundOver) ?? false;
    final learned = _prefs.getInt(_kLearned);
    _learned = learned == null ? null : Duration(minutes: learned);
    _roundMax = Duration(milliseconds: _prefs.getInt(_kRoundMax) ?? 0);
    this.bridge.onChanged = () => sync('changed');
    // Que el servicio esté como dice Ajustes. Lo que llegó con la app cerrada
    // se aplica con el primer [sync].
    this.bridge.setEnabled(enabled);
  }

  /// Solo en Android: en el iPhone una web no puede ver los avisos de otra
  /// app.
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Sin avisos en este tiempo se da el evento por acabado.
  static const Duration idleLimit = Duration(hours: 3);

  static const _kLastSeen = 'companionLastSeen';
  static const _kLastEvent = 'companionLastEvent';
  static const _kDetached = 'companionDetached';
  static const _kRoundOver = 'companionRoundOver';
  static const _kLearned = 'companionRoundMinutes';
  static const _kRoundMax = 'companionRoundMax';

  /// La duración de ronda que se deduce de una lectura del reloj de
  /// Companion: hacia arriba, al minuto y luego a 5 minutos (las rondas son
  /// de 50, 55, 60…). 49:59 y 47:49 dan 50; 52:40 da 55.
  static Duration roundLengthFor(Duration left) {
    final minutes = (left.inSeconds + 59) ~/ 60;
    final rounded = ((minutes + 4) ~/ 5) * 5;
    return Duration(minutes: rounded.clamp(5, 120));
  }

  /// Con la ronda acabada, cuánto tiene que tener de más el reloj de
  /// Companion que lo que se quedó el de la app para ser de una ronda nueva.
  static const Duration newRoundMargin = Duration(minutes: 2);

  final SharedPreferences _prefs;
  final RoundTimer _timer;
  final CompanionBridge bridge;
  final DateTime Function() _clock;

  bool _enabled;
  // El último aviso ya visto: los de antes no se vuelven a aplicar.
  DateTime? _lastSeen;
  // El último aviso del evento de ahora.
  DateTime? _lastEvent;
  bool _detached = false;
  bool _roundOver = false;
  // La duración de ronda de este torneo, aprendida de su reloj, y lo más
  // alto que se le ha visto en la ronda de ahora.
  Duration? _learned;
  Duration _roundMax = Duration.zero;

  /// Tu partida o la ronda se ha acabado y aún no ha empezado otra.
  bool get roundOver => _roundOver;

  /// La duración de ronda de este torneo deducida del reloj de Companion
  /// ([roundLengthFor] de lo más alto visto en la última ronda), o null si
  /// aún no se ha visto. Cada «Ronda iniciada» la usa en vez de la de Ajustes
  /// (que no se toca); se olvida al acabar el torneo.
  Duration? get learnedLength => _learned;

  void _forgetEvent() {
    _detached = false;
    _roundOver = false;
    _learned = null;
    _roundMax = Duration.zero;
  }

  static DateTime? _date(int? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);

  /// Si está activado en Ajustes.
  bool get enabled => _enabled;

  /// Lo enciende o apaga desde Ajustes. Al encenderlo no se aplica lo que
  /// llegó antes: solo los avisos desde ahora.
  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    bridge.setEnabled(value);
    bridge.setScreenEnabled(value);
    if (value) {
      _lastSeen = _clock();
      checkAccess();
    } else {
      _lastEvent = null;
      _forgetEvent();
    }
    _save();
    // Apagado no se apunta nada: se deja escrito antes.
    if (!value && _traces) bridge.log('disabled', const {});
    trace('enabled');
    notifyListeners();
  }

  bool _traces;

  /// «Guardar trazas» (modo pruebas, `AppSettings.tracesEnabled`): sin esto
  /// no se apunta nada, ni aquí ni en el servicio de Android.
  bool get traces => _traces;

  set traces(bool value) {
    if (value == _traces) return;
    _traces = value;
    bridge.setTracesEnabled(value);
  }

  /// Hay un evento de Companion en marcha (un aviso hace menos de
  /// [idleLimit]), enganchado o no.
  bool get inEvent {
    final last = _lastEvent;
    return _enabled &&
        last != null &&
        _clock().difference(last) < idleLimit;
  }

  /// El reloj sigue a Companion: hay un evento y no se ha soltado.
  bool get engaged => inEvent && !_detached;

  /// Si el reloj sigue a Companion en este evento. Se suelta desde la hoja
  /// del reloj; vuelve a engancharse en el evento siguiente.
  bool get attached => !_detached;

  set attached(bool value) {
    if (value == !_detached) return;
    _detached = !value;
    _save();
    trace(value ? 'attached' : 'detached');
    notifyListeners();
  }

  bool? _hasAccess;

  /// Activado pero sin el acceso a notificaciones: no le llega ningún aviso
  /// de Companion. El reloj de la barra lo dice con una cadena rota (en un
  /// torneo, un Motorola lo tuvo así todo el día sin enterarse: solo se veía
  /// en Ajustes).
  bool get needsAccess => _enabled && _hasAccess == false;

  /// Mira si sigue el acceso a notificaciones. Se llama con cada [sync] (al
  /// abrir la app y al volver a ella, también de darlo en Android).
  Future<void> checkAccess() async {
    final access = await bridge.hasAccess();
    if (access == _hasAccess) return;
    _hasAccess = access;
    notifyListeners();
  }

  /// Lee los avisos nuevos y se los aplica al reloj. Se llama al abrir la
  /// app, al volver a ella y cuando el servicio apunta uno.
  Future<void> sync([String why = 'sync']) async {
    if (!_enabled) return;
    await checkAccess();
    final events = await bridge.events();
    trace(why, {'events': events.length});
    apply(events);
  }

  /// Aplica al reloj los avisos que aún no se habían visto, en orden.
  @visibleForTesting
  void apply(List<CompanionEvent> events) {
    if (!_enabled) return;
    final now = _clock();
    final fresh =
        events
            .where((e) => _lastSeen == null || e.at.isAfter(_lastSeen!))
            .toList()
          ..sort((a, b) => a.at.compareTo(b.at));
    for (final event in fresh) {
      _lastSeen = event.at;
      final before = _timerState();
      void traceEvent(String decision) => trace('event', {
        'kind': event.kind.wire,
        'eventAt': event.at.millisecondsSinceEpoch,
        'left': event.left?.inMilliseconds,
        'decision': decision,
        'before': before,
        'after': _timerState(),
      });
      // Lo de un evento ya acabado no se aplica.
      if (now.difference(event.at) >= idleLimit) {
        traceEvent('too-old');
        continue;
      }
      // Se acabó el torneo: ya no hay evento (y el siguiente se engancha).
      if (event.kind == CompanionEventKind.eventEnded) {
        _lastEvent = null;
        _forgetEvent();
        traceEvent('applied');
        continue;
      }
      final last = _lastEvent;
      // Un evento nuevo vuelve a engancharse aunque el anterior se soltara.
      if (last == null || event.at.difference(last) >= idleLimit) {
        _forgetEvent();
      }
      _lastEvent = event.at;
      if (_detached) {
        traceEvent('detached');
        continue;
      }
      switch (event.kind) {
        case CompanionEventKind.eventStarted:
        case CompanionEventKind.eventEnded:
          break;
        case CompanionEventKind.roundStarted:
          _roundOver = false;
          _roundMax = Duration.zero;
          _timer.reset();
          // La duración de este torneo, si ya se ha visto su reloj.
          final learned = _learned;
          if (learned != null && !_timer.chess) _timer.setRoundLength(learned);
          _timer.startFrom(event.at);
        case CompanionEventKind.matchResult:
        case CompanionEventKind.roundCompleted:
          _roundOver = true;
          _timer.pause();
        case CompanionEventKind.screenClock:
          final left = event.left;
          if (left == null) break;
          // Acabada la ronda, el de Companion sigue corriendo para las
          // demás mesas (en el torneo del 2026-12-13 volvió a poner en
          // marcha el contador hasta 0:00): solo vale el de una ronda nueva,
          // que empieza bastante más arriba de donde se quedó el de la app.
          if (_roundOver) {
            if (left <= _timer.remaining + newRoundMargin) {
              traceEvent('round-over');
              continue;
            }
            _roundOver = false;
            _roundMax = Duration.zero;
          }
          // Lo más alto visto en la ronda dice lo que dura (en la ronda
          // recién arrancada, 49:59: 50 minutos).
          if (left > _roundMax) {
            _roundMax = left;
            _learned = roundLengthFor(left);
          }
          _timer.follow(left, event.at);
      }
      traceEvent('applied');
    }
    _save();
    notifyListeners();
  }

  // ---- TRAZAS PROVISIONALES (quitar cuando se sepa todo; ver CLAUDE.md) ----

  /// Cómo está el reloj, para las trazas.
  Map<String, Object?> _timerState() => {
    'mode': _timer.mode.name,
    'running': _timer.running,
    'started': _timer.started,
    'lengthMs': _timer.roundLength.inMilliseconds,
    'shownMs': _timer.shown.inMilliseconds,
  };

  /// Apunta [ev] en el registro de diagnóstico del móvil con el estado del
  /// reloj y del enganche. Se usa también al abrir la app y volver a ella.
  void trace(String ev, [Map<String, Object?> data = const {}]) {
    if (!_enabled || !_traces) return;
    bridge.log(ev, {
      ...data,
      'timer': _timerState(),
      'inEvent': inEvent,
      'attached': attached,
      'learnedMin': _learned?.inMinutes,
    });
  }

  void _save() {
    void setDate(String key, DateTime? value) => value == null
        ? _prefs.remove(key)
        : _prefs.setInt(key, value.millisecondsSinceEpoch);
    setDate(_kLastSeen, _lastSeen);
    setDate(_kLastEvent, _lastEvent);
    _prefs.setBool(_kDetached, _detached);
    _prefs.setBool(_kRoundOver, _roundOver);
    final learned = _learned;
    learned == null
        ? _prefs.remove(_kLearned)
        : _prefs.setInt(_kLearned, learned.inMinutes);
    _prefs.setInt(_kRoundMax, _roundMax.inMilliseconds);
  }

  @override
  void dispose() {
    bridge.onChanged = null;
    super.dispose();
  }
}
