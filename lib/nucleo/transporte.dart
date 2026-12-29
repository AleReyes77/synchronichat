/// Contratos que cumple cada medio de comunicación. Agregar una tecnología nueva es escribir
/// una clase que cumpla uno de estos contratos: el resto de la app no cambia.
library;

import 'dart:typed_data';

enum Medio {
  bluetooth('Bluetooth', velocidad: 40e3, energia: .25, alcance: 'hasta unos 50\u00A0m'),
  wifi('Wi-Fi', velocidad: 2e6, energia: .5, alcance: 'hasta unos 100\u00A0m'),
  radio('Radio LoRa', velocidad: 150, energia: .8, alcance: 'kilómetros, según antena y terreno');

  const Medio(this.nombre, {required this.velocidad, required this.energia, required this.alcance});
  final String nombre;

  /// Bytes por segundo que suele lograr en la práctica.
  final double velocidad;

  /// Gasto de batería relativo, de 0 a 1.
  final double energia;
  final String alcance;
}

enum ModoEnergia { ahorro, normal, emergencia }

/// Conexión directa con otro aparato: un tubo por el que entran y salen bytes en orden.
abstract class Canal {
  Medio get medio;
  Stream<Uint8List> get entrada;
  void enviar(Uint8List datos);

  /// Se llama al saber quién está al otro lado. La mayoría de los medios no lo necesita.
  void identificado(String idVecino) {}
  Future<void> cerrar();
}

/// Medio que forma conexiones uno a uno (Bluetooth, Wi-Fi).
abstract class Transporte {
  Medio get medio;
  bool get activo;

  /// Texto corto para la pantalla de diagnóstico.
  String get estado;

  /// Avisa cada vez que se abre una conexión nueva.
  Stream<Canal> get canales;
  Future<void> iniciar(ModoEnergia modo);
  Future<void> detener();
}

/// Medio en el que todos oyen a todos (radio). No hay conexiones: se emite y quien esté cerca escucha.
abstract class Difusion {
  Medio get medio;
  bool get activo;
  String get estado;
  int get maxPaquete;
  Stream<Uint8List> get paquetes;

  /// Devuelve false si no pudo emitir (apagado o límite legal de tiempo en el aire agotado).
  bool emitir(Uint8List datos);
  Future<void> cerrar();
}
