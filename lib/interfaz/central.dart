/// Estado de la app: une el nodo con Android y avisa a las pantallas cuando algo cambia.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../nucleo/almacen.dart';
import '../nucleo/compresion.dart';
import '../nucleo/nodo.dart';
import '../nucleo/sodio.dart';
import '../nucleo/transporte.dart';
import '../nucleo/transportes/radio_kiss.dart';
import '../nucleo/transportes/red_local.dart';
import '../plataforma/puente.dart';

class Central extends ChangeNotifier {
  Central(this.nodo) {
    nodo
      ..ubicar = (() => Puente.gps(nodo.red.bateria))
      ..alLlegar = (m, titulo) {
        if (!enPantalla || chatAbierto != m.chat) {
          unawaited(Puente.pedir<void>('aviso.mostrar', {'sos': m.prioridad.index == 2}));
        }
      };
    _cambios = nodo.cambios.listen((_) => notifyListeners());
    ble = BluetoothAndroid(nodo.red.idTemporal)..alCambiar = notifyListeners;
    wifi = RedLocal(nodo.red.idTemporal, yaConectado: nodo.conectadoPorWifi);
    ble.canales.listen(nodo.red.agregarCanal);
    wifi.canales.listen(nodo.red.agregarCanal);
  }

  /// Abre la base de datos cifrada con la clave que guarda el chip del teléfono.
  static Future<Central> abrir() async {
    final clave = await Puente.pedir<Uint8List>('boveda.clave');
    final carpeta = await Puente.pedir<String>('carpeta');
    if (clave == null || carpeta == null) throw const Aviso('No se pudo abrir la bóveda de claves.');
    return Central(Nodo(Almacen.abrir('$carpeta/synchronichat.db', clave)));
  }

  final Nodo nodo;
  late final BluetoothAndroid ble;
  late final RedLocal wifi;
  late final StreamSubscription<void> _cambios;
  Timer? _pulso;
  int _vueltas = 0;
  bool encendida = false;

  /// Conversación que se está viendo, para no notificar lo que ya está en pantalla.
  String? chatAbierto;
  bool enPantalla = true;
  bool desbloqueada = false;

  List<({String nombre, String direccion})> wifiDirecto = [];
  bool wifiDirectoActivo = false;
  StreamSubscription<Evento>? _oyenteWfd;

  static Central de(BuildContext c) => c.dependOnInheritedWidgetOfExactType<Alcance>()!.notifier!;

  // ---------- Encender y apagar ----------

  bool get ahorro => nodo.almacen.ajuste('ahorro')?.first == 1;

  ModoEnergia get modo {
    if (nodo.sosActivo) return ModoEnergia.emergencia;
    // Con menos de 15 % de batería se cuida sola.
    return ahorro || nodo.red.bateria < .15 ? ModoEnergia.ahorro : ModoEnergia.normal;
  }

  bool usa(Medio m) => nodo.almacen.ajuste('usa.${m.name}')?.first != 0;

  Future<void> ponerUso(Medio m, bool si) async {
    nodo.almacen.ponerAjuste('usa.${m.name}', Uint8List.fromList([si ? 1 : 0]));
    await encender();
  }

  Future<void> ponerAhorro(bool si) async {
    nodo.almacen.ponerAjuste('ahorro', Uint8List.fromList([si ? 1 : 0]));
    await encender();
  }

  /// Enciende los medios permitidos. Se puede llamar de nuevo para aplicar cambios.
  Future<void> encender() async {
    if (nodo.yo == null) return;
    encendida = true;
    await _medirBateria();
    final m = modo;
    await _probar(ble, m);
    await Puente.pedir<void>('wifi.escuchar', {'si': usa(Medio.wifi)});
    await _probar(wifi, m);
    try {
      await _segundoPlano(m);
    } on Aviso catch (e) {
      // Android puede negarse si la app no está a la vista. La red sigue mientras esté abierta.
      nodo.red.anotar('Segundo plano: $e');
    }
    _pulso ??= Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_latido()));
    notifyListeners();
  }

  Future<void> _segundoPlano(ModoEnergia m) async {
    if (!nodo.opcion('segundoPlano')) return Puente.pedir<void>('servicio.detener');
    await Puente.permiso('avisos');
    await Puente.pedir<void>('servicio.iniciar', {
      'despierto': m != ModoEnergia.ahorro,
      'ubicacion': nodo.sosActivo || nodo.enVivo.isNotEmpty,
    });
  }

  Future<void> _probar(Transporte t, ModoEnergia m) async {
    try {
      await (usa(t.medio) ? t.iniciar(m) : t.detener());
    } on Exception catch (e) {
      nodo.red.anotar('${t.medio.nombre}: $e');
    }
  }

  Future<void> _latido() async {
    final antes = modo;
    if (_vueltas++ % 20 == 0) {
      await _medirBateria();
      if (ble.convieneReintentar) await _probar(ble, antes);
    }
    await nodo.tic();
    if (modo != antes) await encender();
  }

  Future<void> _medirBateria() async => nodo.red.bateria = (await Puente.pedir<int>('bateria.nivel') ?? 100) / 100;

  // ---------- Wi-Fi Direct ----------

  Future<void> buscarWifiDirecto() async {
    if (!await Puente.permiso('wifi')) throw const Aviso('Falta el permiso para buscar por Wi-Fi.');
    _oyenteWfd ??= Puente.eventos.where((e) => e['t'] == 'wfd').listen((e) {
      switch (e['e']) {
        case 'vistos':
          wifiDirecto = [
            for (final d in (e['lista']! as List<Object?>).cast<Evento>())
              (nombre: '${d['nombre']}', direccion: '${d['direccion']}'),
          ];
        case 'unido':
          nodo.red.anotar('Grupo Wi-Fi Direct formado');
        case 'error':
          nodo.red.anotar('Wi-Fi Direct: ${e['texto']}');
      }
      notifyListeners();
    });
    final fallo = await Puente.pedir<String>('wfd.iniciar');
    if (fallo != null) throw Aviso(fallo);
    wifiDirectoActivo = true;
    notifyListeners();
  }

  Future<void> detenerWifiDirecto() async {
    await Puente.pedir<void>('wfd.detener');
    await _oyenteWfd?.cancel();
    _oyenteWfd = null;
    wifiDirectoActivo = false;
    wifiDirecto = [];
    notifyListeners();
  }

  // ---------- Radio ----------

  Future<void> conectarRadio(String ruta, ConfiguracionRadio c, String claveDeRed) async {
    final clave = claveDeRed.trim().isEmpty
        ? null
        : Sodio.i.claveDe(utf8.encode(claveDeRed.trim()), utf8.encode('synchro/redradio'));
    final puerto = await PuertoAndroid.abrir(ruta);
    await nodo.red.ponerRadio(RadioKiss(puerto, c, claveRed: clave));
    notifyListeners();
  }

  Future<void> desconectarRadio() async {
    await nodo.red.ponerRadio(null);
    notifyListeners();
  }

  // ---------- Acciones de la persona ----------

  Future<Ubicacion> miUbicacion() async {
    if (!await Puente.permiso('gps')) throw const Aviso('Activa el permiso de ubicación para compartirla.');
    final u = await Puente.gps(nodo.red.bateria);
    if (u == null) throw const Aviso('El GPS no encontró señal. Intenta al aire libre.');
    return u;
  }

  Future<bool> desbloquear() async {
    if (!nodo.opcion('bloqueo') || desbloqueada) return desbloqueada = true;
    desbloqueada = await Puente.pedir<bool>('bloqueo.pedir') ?? false;
    notifyListeners();
    return desbloqueada;
  }

  Future<void> aplicarPantallaSegura() => Puente.pedir<void>('pantalla.segura', {'si': nodo.opcion('segura')});

  /// Borrado de emergencia: destruye la clave y con ella todo lo guardado.
  Future<void> borrarTodo() async {
    _pulso?.cancel();
    await _cambios.cancel();
    await ble.detener();
    await wifi.detener();
    await Puente.pedir<void>('servicio.detener');
    await nodo.cerrar();
    await Puente.pedir<void>('boveda.destruir');
  }
}

/// Pone la [Central] al alcance de cualquier pantalla.
class Alcance extends InheritedNotifier<Central> {
  const Alcance({required Central central, required super.child, super.key}) : super(notifier: central);
}
