/// Lado Dart del puente con Android. Las funciones nativas están en Puente.kt.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../nucleo/compresion.dart';
import '../nucleo/nodo.dart';
import '../nucleo/transporte.dart';
import '../nucleo/transportes/radio_kiss.dart';

typedef Evento = Map<Object?, Object?>;

class Puente {
  static const _canal = MethodChannel('synchronichat/sistema');

  /// Lo que Android avisa por su cuenta: datos que llegan, conexiones, errores.
  static final Stream<Evento> eventos = const EventChannel('synchronichat/eventos')
      .receiveBroadcastStream()
      .map((e) => e as Evento)
      .asBroadcastStream();

  /// Llama a una función nativa. En las pruebas, donde no hay Android, devuelve null.
  static Future<T?> pedir<T>(String nombre, [Map<String, Object?>? datos]) async {
    try {
      return await _canal.invokeMethod<T>(nombre, datos);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw Aviso(e.message ?? 'Android no pudo completar la acción.');
    }
  }

  static Future<bool> permiso(String grupo) async => await pedir<bool>('permisos.pedir', {'grupo': grupo}) ?? false;

  /// Lee el GPS una vez. Devuelve null si no hay permiso o señal.
  static Future<Ubicacion?> gps(double bateria) async {
    final m = await pedir<Evento>('gps.actual');
    if (m == null) return null;
    return Ubicacion(m['lat']! as double, m['lon']! as double, precision: m['precision']! as double, bateria: bateria);
  }
}

/// Una conexión Bluetooth abierta.
class CanalBle extends Canal {
  CanalBle(this.numero);
  final int numero;
  final StreamController<Uint8List> llegada = StreamController();

  @override
  Medio get medio => Medio.bluetooth;
  @override
  Stream<Uint8List> get entrada => llegada.stream;
  @override
  void enviar(Uint8List datos) => unawaited(Puente.pedir<void>('ble.enviar', {'con': numero, 'datos': datos}));
  @override
  void identificado(String idVecino) =>
      unawaited(Puente.pedir<void>('ble.identificar', {'con': numero, 'id': idVecino}));
  @override
  Future<void> cerrar() => Puente.pedir<void>('ble.cerrar', {'con': numero});
}

class BluetoothAndroid implements Transporte {
  BluetoothAndroid(this.idTemporal) {
    Puente.eventos.where((e) => e['t'] == 'ble').listen(_evento, onError: (_) {});
  }

  final Uint8List idTemporal;
  final Map<int, CanalBle> _abiertos = {};
  final StreamController<Canal> _canales = StreamController.broadcast();
  bool _activo = false;
  String _estado = 'Apagado';

  /// Modo con el que se quiere funcionar, o null si la persona no usa este medio.
  ModoEnergia? _modo;
  bool _sinPermiso = false;

  /// Avisa a la pantalla cuando cambia el estado.
  void Function()? alCambiar;

  /// Está apagado por algo que puede haberse arreglado solo, como el modo avión.
  bool get convieneReintentar => !_activo && _modo != null && !_sinPermiso;

  @override
  Medio get medio => Medio.bluetooth;
  @override
  bool get activo => _activo;
  @override
  String get estado => _activo ? 'Buscando teléfonos cercanos' : _estado;
  @override
  Stream<Canal> get canales => _canales.stream;

  void _evento(Evento e) {
    final n = e['con'] as int?;
    switch (e['e']) {
      case 'abierta':
        _canales.add(_abiertos[n!] = CanalBle(n));
      case 'datos':
        _abiertos[n]?.llegada.add(e['datos']! as Uint8List);
      case 'cerrada':
        unawaited(_abiertos.remove(n)?.llegada.close());
      case 'error':
        _estado = e['texto']! as String;
      case 'apagado':
        _activo = false;
        _estado = 'El Bluetooth está apagado';
        alCambiar?.call();
      case 'disponible':
        if (_modo != null) unawaited(iniciar(_modo!));
    }
  }

  @override
  Future<void> iniciar(ModoEnergia modo) async {
    _modo = modo;
    _sinPermiso = !await Puente.permiso('cerca');
    if (_sinPermiso) {
      _activo = false;
      _estado = 'Falta el permiso de dispositivos cercanos';
      return;
    }
    final fallo = await Puente.pedir<String>('ble.iniciar', {'id': idTemporal, 'modo': modo.index});
    _activo = fallo == null;
    _estado = fallo ?? _estado;
    alCambiar?.call();
  }

  @override
  Future<void> detener() async {
    _modo = null;
    _activo = false;
    _estado = 'Apagado';
    await Puente.pedir<void>('ble.detener');
  }
}

/// Cable o Bluetooth hacia la radio LoRa.
class PuertoAndroid implements PuertoSerie {
  PuertoAndroid._() {
    _oyente = Puente.eventos.where((e) => e['t'] == 'radio').listen((e) {
      if (e['e'] == 'datos') _entrada.add(e['datos']! as Uint8List);
      if (e['e'] == 'cerrada') unawaited(_entrada.close());
    });
  }

  static Future<PuertoAndroid> abrir(String ruta) async {
    final p = PuertoAndroid._();
    try {
      await Puente.pedir<void>('radio.abrir', {'ruta': ruta});
      return p;
    } on Aviso {
      await p._oyente.cancel();
      rethrow;
    }
  }

  late final StreamSubscription<Evento> _oyente;
  final StreamController<Uint8List> _entrada = StreamController();

  @override
  Stream<Uint8List> get entrada => _entrada.stream;
  @override
  void escribir(Uint8List datos) => unawaited(Puente.pedir<void>('radio.escribir', {'datos': datos}));
  @override
  Future<void> cerrar() async {
    await _oyente.cancel();
    await Puente.pedir<void>('radio.cerrar');
  }
}
