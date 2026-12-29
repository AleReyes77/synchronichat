/// Conexión cifrada entre dos teléfonos vecinos. Es una segunda capa por encima del cifrado de los mensajes:
/// quien escuche el aire no ve ni siquiera las pistas ni cuántos paquetes viajan.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'sodio.dart';
import 'transporte.dart';

/// Tipos de trama que se intercambian los vecinos.
enum Trama { hola, paquete, recibido, inventario, adios }

class Enlace {
  Enlace(this.canal, this.miId, {required this.alAbrir, required this.alRecibir, required this.alCerrar}) {
    _oyente = canal.entrada.listen(_llegada, onError: (_) => cerrar(), onDone: cerrar);
    _limite = Timer(const Duration(seconds: 12), cerrar);
    canal.enviar(unir([_firma, _efimera.publica, miId]));
  }

  static final Uint8List _firma = Uint8List.fromList(ascii.encode('SYN1'));
  static const _largoSaludo = 4 + 32 + 8;
  static const maxTrama = 16 * 1024;

  final Canal canal;

  /// Identificador al azar de este arranque de la app. No identifica a la persona.
  final Uint8List miId;
  final void Function(Enlace) alAbrir;
  final void Function(Enlace, Trama, Uint8List) alRecibir;
  final void Function(Enlace) alCerrar;

  final ParClaves _efimera = Sodio.i.nuevoParDh();
  late final StreamSubscription<Uint8List> _oyente;
  late final Timer _limite;
  Uint8List _pendiente = Uint8List(0);
  late Uint8List _claveEnvio, _claveRecibo;
  int _enviadas = 0, _recibidas = 0;

  String? idVecino;
  bool cerrado = false;
  bool get abierto => idVecino != null && !cerrado;

  /// Qué tan bien responde este enlace, de 0 a 1. Lo usa el motor de conectividad.
  double fiabilidad = .8;

  /// Última vez que llegó algo. Sirve para detectar conexiones muertas.
  DateTime ultimaSenal = DateTime.now();

  /// Tiempo de ida y vuelta medido, en segundos.
  double demora = .3;

  void anotar({required bool exito, double? segundos}) {
    fiabilidad = fiabilidad * .8 + (exito ? .2 : 0);
    if (segundos != null) demora = demora * .7 + segundos * .3;
  }

  void _llegada(Uint8List datos) {
    if (cerrado) return;
    ultimaSenal = DateTime.now();
    try {
      _pendiente = unir([_pendiente, datos]);
      if (idVecino == null && !_leerSaludo()) return;
      while (!cerrado && _pendiente.length >= 3) {
        final largo = Lector(_pendiente).u24();
        if (largo > maxTrama) throw const FormatoInvalido('trama demasiado grande');
        if (_pendiente.length < 3 + largo) break;
        final cifrada = _pendiente.sublist(3, 3 + largo);
        _pendiente = _pendiente.sublist(3 + largo);
        final claro = Sodio.i.abrir(_claveRecibo, _nonce(_recibidas++), cifrada);
        if (claro == null || claro.isEmpty || claro[0] >= Trama.values.length) {
          throw const FormatoInvalido('trama alterada');
        }
        alRecibir(this, Trama.values[claro[0]], claro.sublist(1));
      }
    } on Exception {
      cerrar();
    }
  }

  /// Primer intercambio: cada lado manda una clave de un solo uso y de las dos sale la clave del enlace.
  bool _leerSaludo() {
    if (_pendiente.length < _largoSaludo) return false;
    final l = Lector(_pendiente);
    if (!Sodio.i.iguales(l.bytes(4), _firma)) throw const FormatoInvalido('no habla Synchronichat');
    final suya = l.bytes(32), suId = l.bytes(8);
    if (aHex(suId) == aHex(miId)) throw const FormatoInvalido('conexión conmigo mismo');
    _pendiente = _pendiente.sublist(_largoSaludo);
    final yoPrimero = aHex(_efimera.publica).compareTo(aHex(suya)) < 0;
    final a = [..._efimera.publica, ...miId], b = [...suya, ...suId];
    final k = Sodio.i.huella(
      yoPrimero ? [...a, ...b] : [...b, ...a],
      clave: Sodio.i.acuerdo(_efimera.secreta, suya),
      n: 64,
    );
    _claveEnvio = k.sublist(yoPrimero ? 0 : 32, yoPrimero ? 32 : 64);
    _claveRecibo = k.sublist(yoPrimero ? 32 : 0, yoPrimero ? 64 : 32);
    idVecino = aHex(suId);
    canal.identificado(idVecino!);
    _limite.cancel();
    alAbrir(this);
    return true;
  }

  /// Cada trama usa un número distinto, así una trama repetida o cambiada de orden no abre.
  static Uint8List _nonce(int n) => Uint8List(Sodio.largoNonce)..buffer.asByteData().setUint64(0, n);

  void enviar(Trama t, [List<int> datos = const []]) {
    if (!abierto) return;
    final c = Sodio.i.sellar(_claveEnvio, _nonce(_enviadas++), [t.index, ...datos]);
    canal.enviar(
      (Escritor()
            ..u24(c.length)
            ..bytes(c))
          .listo(),
    );
  }

  void cerrar() {
    if (cerrado) return;
    cerrado = true;
    _limite.cancel();
    unawaited(_oyente.cancel());
    unawaited(canal.cerrar());
    alCerrar(this);
  }
}
