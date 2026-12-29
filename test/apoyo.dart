/// Piezas para probar la red sin teléfonos: cables de mentira y un reloj que se puede adelantar.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/nucleo/almacen.dart';
import 'package:synchronichat/nucleo/nodo.dart';
import 'package:synchronichat/nucleo/transporte.dart';

class RelojFalso {
  DateTime ahora = DateTime.utc(2026, 6, 1, 12);
  DateTime leer() => ahora;
  void pasar(Duration d) => ahora = ahora.add(d);
}

/// Dos puntas unidas: lo que se manda por una sale por la otra.
class Cable extends Canal {
  Cable._(this.medio);

  static (Cable, Cable) par([Medio medio = Medio.bluetooth]) {
    final a = Cable._(medio), b = Cable._(medio);
    a._otro = b;
    b._otro = a;
    return (a, b);
  }

  @override
  final Medio medio;
  late final Cable _otro;
  final StreamController<Uint8List> _entrada = StreamController();
  bool _cortado = false;

  /// Todo lo que pasó por el cable, como lo vería alguien que escucha el aire.
  final List<int> escuchado = [];

  /// Permite simular a un atacante que cambia los datos en el camino.
  Uint8List Function(Uint8List)? alterar;

  @override
  Stream<Uint8List> get entrada => _entrada.stream;

  @override
  void enviar(Uint8List datos) {
    escuchado.addAll(datos);
    if (!_otro._cortado) _otro._entrada.add(alterar?.call(datos) ?? datos);
  }

  @override
  Future<void> cerrar() async {
    for (final c in [this, _otro]) {
      if (c._cortado) continue;
      c._cortado = true;
      unawaited(c._entrada.close());
    }
  }
}

final List<Nodo> _creados = [];

/// Crea una persona con su teléfono simulado.
Future<Nodo> persona(String nombre, RelojFalso reloj, {Almacen? almacen}) async {
  final n = Nodo(almacen ?? Almacen.enMemoria(), reloj: reloj.leer)..crearIdentidad(nombre);
  _creados.add(n);
  // El canal de emergencias se calcula en segundo plano: se espera para que las pruebas sean parejas.
  await hasta(() => n.canales.isNotEmpty);
  return n;
}

Future<void> cerrarPersonas() async {
  for (final n in _creados) {
    await n.cerrar();
  }
  _creados.clear();
}

/// Acerca dos teléfonos. Devuelve el cable, para poder separarlos.
Cable acercar(Nodo a, Nodo b, [Medio medio = Medio.bluetooth]) {
  final (x, y) = Cable.par(medio);
  a.red.agregarCanal(x);
  b.red.agregarCanal(y);
  return x;
}

/// Hace que dos personas ya se hayan escaneado el QR.
void presentar(Nodo a, Nodo b) {
  a.agregarContacto(b.miTarjeta, enPersona: true);
  b.agregarContacto(a.miTarjeta, enPersona: true);
}

/// Espera a que se cumpla algo, dando vida a los nodos mientras tanto.
Future<void> hasta(bool Function() listo, {List<Nodo> nodos = const [], String motivo = ''}) async {
  final limite = DateTime.now().add(const Duration(seconds: 15));
  while (!listo()) {
    if (DateTime.now().isAfter(limite)) fail('No se cumplió a tiempo: $motivo');
    for (final n in nodos) {
      await n.tic();
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

/// Deja correr un momento la red, para comprobar que algo NO pasa.
Future<void> reposar(List<Nodo> nodos) async {
  for (var i = 0; i < 12; i++) {
    for (final n in nodos) {
      await n.tic();
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}
