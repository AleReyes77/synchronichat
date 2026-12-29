/// Lectura y escritura de datos binarios. Todo lo que viaja por la red se arma aquí, byte a byte,
/// para que los mensajes ocupen lo mínimo posible.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Fuente de la hora. En las pruebas se reemplaza para simular que pasan días.
typedef Reloj = DateTime Function();

/// Se lanza cuando llegan datos mal formados. Nunca se confía en lo que manda otro aparato.
class FormatoInvalido implements Exception {
  const FormatoInvalido(this.motivo);
  final String motivo;
  @override
  String toString() => 'FormatoInvalido: $motivo';
}

/// Convierte bytes a texto hexadecimal (dos letras por byte).
String aHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Convierte texto hexadecimal a bytes.
Uint8List deHex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

/// Une varias listas de bytes en una sola.
Uint8List unir(Iterable<List<int>> partes) {
  final b = BytesBuilder(copy: false);
  for (final p in partes) {
    b.add(p);
  }
  return b.takeBytes();
}

/// Segundos transcurridos desde 1970: la forma en que se guardan las fechas.
int segundos(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

/// Arma un mensaje binario campo por campo.
class Escritor {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void u8(int v) => _b.addByte(v & 0xff);
  void u16(int v) => bytes([v >> 8 & 0xff, v & 0xff]);
  void u24(int v) => bytes([v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff]);
  void u32(int v) => bytes([v >> 24 & 0xff, v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff]);
  void bytes(List<int> v) => _b.add(v);

  /// Bytes de largo variable: primero dos bytes con el largo y luego el contenido.
  void conLargo(List<int> v) {
    if (v.length > 0xffff) throw const FormatoInvalido('campo demasiado largo');
    u16(v.length);
    bytes(v);
  }

  void texto(String s) => conLargo(utf8.encode(s));

  Uint8List listo() => _b.takeBytes();
}

/// Lee un mensaje binario campo por campo y comprueba que nunca se pase del final.
class Lector {
  Lector(this.datos);
  final Uint8List datos;
  int _pos = 0;

  int get restantes => datos.length - _pos;

  Uint8List bytes(int n) {
    if (n < 0 || n > restantes) throw const FormatoInvalido('datos incompletos');
    final r = Uint8List.fromList(Uint8List.sublistView(datos, _pos, _pos + n));
    _pos += n;
    return r;
  }

  int _entero(int n) => bytes(n).fold(0, (acumulado, b) => acumulado << 8 | b);
  int u8() => _entero(1);
  int u16() => _entero(2);
  int u24() => _entero(3);
  int u32() => _entero(4);
  Uint8List conLargo() => bytes(u16());
  String texto() => utf8.decode(conLargo(), allowMalformed: true);
  Uint8List resto() => bytes(restantes);
}
