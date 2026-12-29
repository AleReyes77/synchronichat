/// Compresión pensada para radio: cada byte que se ahorra es tiempo de antena y batería.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bytes.dart';

/// Frases que se repiten en emergencias. Los dos teléfonos las conocen, así que viajan casi gratis.
final Uint8List _diccionario = Uint8List.fromList(
  utf8.encode(
    'buenos días buenas tardes buenas noches gracias por favor mañana ahora hoy cuando donde estoy bien estamos bien '
    'no hay señal no hay luz no hay agua no hay paso el camino la carretera el puente está bloqueado cerrado abierto '
    'necesito necesitamos ayuda comida agua medicinas médico ambulancia bomberos hospital refugio batería heridos '
    'herido niños personas familia casa comunidad río lluvia inundación derrumbe incendio terremoto huracán '
    'estoy en camino llegamos a las horas minutos kilómetros norte sur este oeste coordenadas indicadas ubicación '
    'nos vemos en el punto de encuentro ¿dónde estás? ¿cómo estás? ¿están bien? ya voy espérame aquí ok sí no ',
  ),
);

final ZLibCodec _zlib = ZLibCodec(level: 9, dictionary: _diccionario);

/// Los primeros 6 bytes que escribe zlib son siempre iguales (formato y diccionario): no hace falta mandarlos.
final List<int> _inicio = _zlib.encode(const []).sublist(0, 6);

/// Junta la salida del descompresor y corta si crece demasiado ("bomba" de compresión).
class _ConTope implements Sink<List<int>> {
  _ConTope(this.tope);
  final int tope;
  final BytesBuilder junta = BytesBuilder(copy: true);
  @override
  void add(List<int> b) {
    if (junta.length + b.length > tope) throw const FormatoInvalido('texto demasiado grande');
    junta.add(b);
  }

  @override
  void close() {}
}

/// Largo máximo de un texto en bytes. Así siempre cabe en un solo paquete.
const int maxTexto = 8000;

/// Comprime un texto. El primer byte dice el método: 0 sin comprimir, 1 zlib con diccionario.
Uint8List comprimirTexto(String s) {
  final plano = utf8.encode(s);
  if (plano.length > maxTexto) throw const FormatoInvalido('texto demasiado grande');
  final chico = _zlib.encode(plano).sublist(_inicio.length);
  return chico.length < plano.length
      ? unir([
          const [1],
          chico,
        ])
      : unir([
          const [0],
          plano,
        ]);
}

String descomprimirTexto(Uint8List b) {
  if (b.isEmpty) return '';
  final datos = Uint8List.sublistView(b, 1);
  if (b[0] == 0) return utf8.decode(datos, allowMalformed: true);
  if (b[0] != 1) throw const FormatoInvalido('compresión desconocida');
  final salida = _ConTope(maxTexto);
  try {
    _zlib.decoder.startChunkedConversion(salida)
      ..add(_inicio)
      ..add(datos)
      ..close();
  } on FormatException {
    throw const FormatoInvalido('texto comprimido dañado');
  }
  return utf8.decode(salida.junta.takeBytes(), allowMalformed: true);
}

/// Un punto en el mapa con datos útiles para un rescate. Cabe en 8 bytes, con error menor a 1,2 metros.
class Ubicacion {
  const Ubicacion(this.latitud, this.longitud, {this.precision = 10, this.bateria = 1, this.nota = 0});

  final double latitud;
  final double longitud;

  /// Error del GPS en metros. Se guarda como potencia de 2 (de 1 m a 32 km).
  final double precision;

  /// Batería de 0 a 1. Se guarda en 16 niveles.
  final double bateria;

  /// Estado de 0 a 31: 0 normal, 1 SOS, 2 estoy a salvo.
  final int nota;

  /// Falso cuando el GPS no dio posición (se manda 0, 0).
  bool get valida => latitud != 0 || longitud != 0;

  static const _paso = 100000;

  Uint8List comprimir() {
    final la = ((latitud.clamp(-90, 90) + 90) * _paso).round();
    final lo = ((longitud.clamp(-180, 180) + 180) * _paso).round();
    var p = 0;
    while (p < 15 && (1 << p) < precision) {
      p++;
    }
    final v = la << 39 | lo << 13 | p << 9 | (bateria.clamp(0, 1) * 15).round() << 5 | (nota & 31);
    return (Escritor()
          ..u32(v >>> 32)
          ..u32(v))
        .listo();
  }

  static Ubicacion descomprimir(Uint8List b) {
    if (b.length != 8) throw const FormatoInvalido('ubicación dañada');
    final l = Lector(b);
    final v = l.u32() << 32 | l.u32();
    final la = v >>> 39 & 0x1ffffff, lo = v >>> 13 & 0x3ffffff;
    if (la > 180 * _paso || lo > 360 * _paso) throw const FormatoInvalido('coordenadas imposibles');
    return Ubicacion(
      la / _paso - 90,
      lo / _paso - 180,
      precision: (1 << (v >>> 9 & 15)).toDouble(),
      bateria: (v >>> 5 & 15) / 15,
      nota: v & 31,
    );
  }

  @override
  String toString() => '${latitud.toStringAsFixed(5)}, ${longitud.toStringAsFixed(5)}';
}
