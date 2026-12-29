/// Radio LoRa externa conectada por USB o Bluetooth. Habla el protocolo KISS con los comandos de RNode,
/// el firmware abierto que usa el proyecto Reticulum en placas como LilyGO T-Beam o Heltec.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../bytes.dart';
import '../sodio.dart';
import '../transporte.dart';

/// Cable o conexión serie con la radio.
abstract class PuertoSerie {
  Stream<Uint8List> get entrada;
  void escribir(Uint8List datos);
  Future<void> cerrar();
}

class ConfiguracionRadio {
  const ConfiguracionRadio(
    this.nombre,
    this.frecuencia, {
    this.ancho = 125000,
    this.factor = 9,
    this.correccion = 5,
    this.potencia = 14,
    this.aire = .01,
  });

  factory ConfiguracionRadio.leer(Uint8List b) {
    final l = Lector(b);
    return ConfiguracionRadio(
      l.texto(),
      l.u32(),
      ancho: l.u32(),
      factor: l.u8(),
      correccion: l.u8(),
      potencia: l.u8(),
      aire: l.u16() / 1000,
    );
  }

  final String nombre;

  /// Frecuencia central en hercios.
  final int frecuencia;
  final int ancho;

  /// Factor de dispersión (7 a 12): más alto llega más lejos, pero es más lento.
  final int factor;
  final int correccion;

  /// Potencia en dBm.
  final int potencia;

  /// Fracción de cada hora que se permite transmitir. En Europa la ley exige 1 %.
  final double aire;

  static const preajustes = [
    ConfiguracionRadio('América 915 MHz', 914875000, potencia: 17, aire: .1),
    ConfiguracionRadio('Europa 868 MHz', 868100000),
    ConfiguracionRadio('Asia 433 MHz', 433775000, potencia: 10),
  ];

  Uint8List serializar() =>
      (Escritor()
            ..texto(nombre)
            ..u32(frecuencia)
            ..u32(ancho)
            ..u8(factor)
            ..u8(correccion)
            ..u8(potencia)
            ..u16((aire * 1000).round()))
          .listo();

  /// Segundos que tarda en salir un paquete de [n] bytes. Es la fórmula del fabricante del chip (Semtech).
  double segundosEnAire(int n) {
    final simbolo = pow(2, factor) / ancho;
    final lento = factor >= 11 && ancho == 125000 ? 1 : 0;
    final bits = 8 * n - 4 * factor + 28 + 16;
    final bloques = 8 + max((bits / (4 * (factor - 2 * lento))).ceil() * correccion, 0);
    return (8 + 4.25 + bloques) * simbolo;
  }
}

/// Codificación KISS: cada trama va entre dos bytes C0; si el dato trae un C0 se escribe de otra forma.
class Kiss {
  static const fin = 0xC0, escape = 0xDB, finEscapado = 0xDC, escapeEscapado = 0xDD;

  static Uint8List codificar(int comando, List<int> datos) {
    final e = BytesBuilder()
      ..addByte(fin)
      ..addByte(comando);
    for (final b in datos) {
      switch (b) {
        case fin:
          e.add(const [escape, finEscapado]);
        case escape:
          e.add(const [escape, escapeEscapado]);
        default:
          e.addByte(b);
      }
    }
    return (e..addByte(fin)).toBytes();
  }

  final List<int> _trama = [];
  bool _dentro = false, _escapado = false;

  /// Recibe bytes sueltos y devuelve las tramas completas como (comando, datos).
  List<(int, Uint8List)> decodificar(Uint8List bytes) {
    final salida = <(int, Uint8List)>[];
    for (final b in bytes) {
      if (b == fin) {
        if (_dentro && _trama.isNotEmpty) salida.add((_trama[0], Uint8List.fromList(_trama.sublist(1))));
        _trama.clear();
        _dentro = true;
        _escapado = false;
      } else if (_dentro) {
        if (_escapado) {
          _trama.add(b == finEscapado ? fin : (b == escapeEscapado ? escape : b));
          _escapado = false;
        } else if (b == escape) {
          _escapado = true;
        } else {
          _trama.add(b);
        }
        // Una trama que nunca termina es basura: se descarta.
        if (_trama.length > 1200) _dentro = false;
      }
    }
    return salida;
  }
}

class RadioKiss implements Difusion {
  RadioKiss(this._puerto, this.configuracion, {this._claveRed, Reloj? reloj}) : _reloj = reloj ?? DateTime.now {
    _oyente = _puerto.entrada.listen(
      (b) => _kiss.decodificar(b).forEach(_llego),
      onError: (_) => cerrar(),
      onDone: cerrar,
    );
    _configurar();
  }

  static const _datos = 0x00, _frecuencia = 0x01, _ancho = 0x02, _potencia = 0x03, _factor = 0x04, _correccion = 0x05;
  static const _encender = 0x06, _detectar = 0x08, _rssi = 0x23, _error = 0x90;

  final PuertoSerie _puerto;
  final ConfiguracionRadio configuracion;

  /// Clave opcional compartida por el grupo: oculta hasta la cabecera de los paquetes en el aire.
  final Uint8List? _claveRed;
  final Reloj _reloj;
  final Kiss _kiss = Kiss();
  final StreamController<Uint8List> _paquetes = StreamController.broadcast();
  final List<(DateTime, double)> _emisiones = [];
  late final StreamSubscription<Uint8List> _oyente;
  bool _detectada = false, _cerrada = false;
  int? _senal;
  String? _fallo;

  @override
  Medio get medio => Medio.radio;
  @override
  bool get activo => _detectada && !_cerrada && _fallo == null;
  @override
  int get maxPaquete => 480 - (_claveRed == null ? 0 : 24);
  @override
  Stream<Uint8List> get paquetes => _paquetes.stream;

  @override
  String get estado {
    if (_cerrada) return 'Desconectada';
    if (_fallo != null) return 'La radio informó un error: $_fallo';
    if (!_detectada) return 'Esperando respuesta de la radio…';
    final uso = (_usado() / (3600 * configuracion.aire) * 100).round();
    return '${configuracion.nombre} · cupo de aire usado $uso %${_senal == null ? '' : ' · señal $_senal dBm'}';
  }

  void _comando(int c, List<int> datos) => _puerto.escribir(Kiss.codificar(c, datos));

  void _configurar() {
    final c = configuracion;
    List<int> u32(int v) => (Escritor()..u32(v)).listo();
    _comando(_detectar, const [0x73]);
    _comando(_frecuencia, u32(c.frecuencia));
    _comando(_ancho, u32(c.ancho));
    _comando(_potencia, [c.potencia]);
    _comando(_factor, [c.factor]);
    _comando(_correccion, [c.correccion]);
    _comando(_encender, const [1]);
  }

  void _llego((int, Uint8List) trama) {
    final (comando, datos) = trama;
    switch (comando) {
      case _detectar:
        _detectada = datos.isNotEmpty && datos[0] == 0x46;
      case _rssi:
        if (datos.isNotEmpty) _senal = datos[0] - 157;
      case _error:
        _fallo = datos.isEmpty ? 'desconocido' : '0x${datos[0].toRadixString(16)}';
      case _datos:
        final p = _descubrir(datos);
        if (p != null) _paquetes.add(p);
    }
  }

  static Uint8List _nonceDe(List<int> azar) => Uint8List(Sodio.largoNonce)..setAll(0, azar);

  Uint8List? _descubrir(Uint8List b) {
    final k = _claveRed;
    if (k == null) return b;
    return b.length < 24 ? null : Sodio.i.abrir(k, _nonceDe(b.sublist(0, 8)), b.sublist(8));
  }

  double _usado() {
    final desde = _reloj().subtract(const Duration(hours: 1));
    _emisiones.removeWhere((e) => e.$1.isBefore(desde));
    return _emisiones.fold(0, (s, e) => s + e.$2);
  }

  @override
  bool emitir(Uint8List datos) {
    if (!activo || datos.length > maxPaquete) return false;
    var salida = datos;
    if (_claveRed != null) {
      final azar = Sodio.i.aleatorio(8);
      salida = unir([azar, Sodio.i.sellar(_claveRed, _nonceDe(azar), datos)]);
    }
    final tiempo = configuracion.segundosEnAire(salida.length);
    if (_usado() + tiempo > 3600 * configuracion.aire) return false;
    _emisiones.add((_reloj(), tiempo));
    _comando(_datos, salida);
    return true;
  }

  @override
  Future<void> cerrar() async {
    if (_cerrada) return;
    _comando(_encender, const [0]);
    _cerrada = true;
    await _oyente.cancel();
    await _puerto.cerrar();
    await _paquetes.close();
  }
}
