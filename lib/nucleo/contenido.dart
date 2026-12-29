/// Lo que va dentro del cifrado: qué tipo de mensaje es y sus datos.
library;

import 'dart:typed_data';

import 'bytes.dart';

enum Tipo { texto, ubicacion, sos, aSalvo, archivo, voz, trozo, grupo, perfil, despedida }

/// Importancia de un mensaje. Decide cuántas copias viajan y cuánto tiempo viven en la red.
enum Prioridad { normal, alta, critica }

class Contenido {
  const Contenido(
    this.tipo,
    this.idMensaje,
    this.creado,
    this.cuerpo, {
    this.grupo,
    this.duracion = 0,
    this.saltosInicio = 0,
  });

  final Tipo tipo;

  /// Ocho bytes al azar que identifican el mensaje en la conversación.
  final Uint8List idMensaje;
  final int creado;
  final Uint8List cuerpo;

  /// Grupo al que pertenece, o null si es una conversación de dos.
  final Uint8List? grupo;

  /// Segundos que vive en pantalla antes de borrarse solo. Cero: no se borra.
  final int duracion;

  /// Saltos con los que salió el paquete. Viaja cifrado: así solo el destinatario sabe cuántos dio.
  final int saltosInicio;

  static const _conGrupo = 0x40, _conDuracion = 0x80;

  Uint8List serializar() {
    final e = Escritor()
      ..u8(tipo.index | (grupo != null ? _conGrupo : 0) | (duracion > 0 ? _conDuracion : 0))
      ..u8(saltosInicio)
      ..bytes(idMensaje)
      ..u32(creado);
    if (grupo != null) e.bytes(grupo!);
    if (duracion > 0) e.u32(duracion);
    e.bytes(cuerpo);
    return rellenar(e.listo());
  }

  static Contenido leer(Uint8List b) {
    final l = Lector(quitarRelleno(b));
    final marca = l.u8();
    final t = marca & 0x3f;
    if (t >= Tipo.values.length) throw const FormatoInvalido('tipo de contenido desconocido');
    final saltos = l.u8();
    final id = l.bytes(8), creado = l.u32();
    final grupo = marca & _conGrupo != 0 ? l.bytes(8) : null;
    final duracion = marca & _conDuracion != 0 ? l.u32() : 0;
    return Contenido(Tipo.values[t], id, creado, l.resto(), grupo: grupo, duracion: duracion, saltosInicio: saltos);
  }
}

/// Tamaños fijos a los que se rellena todo mensaje, para que el largo no delate el contenido.
const List<int> _escalones = [48, 80, 112, 176, 304, 560, 1072, 2096, 4144, 8240];

Uint8List rellenar(Uint8List b) {
  final meta = _escalones.firstWhere((x) => x > b.length, orElse: () => (b.length ~/ 8192 + 1) * 8192);
  return Uint8List(meta)
    ..setAll(0, b)
    ..[b.length] = 0x80;
}

Uint8List quitarRelleno(Uint8List b) {
  var i = b.length - 1;
  while (i >= 0 && b[i] == 0) {
    i--;
  }
  if (i < 0 || b[i] != 0x80) throw const FormatoInvalido('relleno dañado');
  return Uint8List.sublistView(b, 0, i);
}
