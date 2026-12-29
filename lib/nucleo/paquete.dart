/// El "sobre" que viaja de teléfono en teléfono. No dice quién envía ni para quién es:
/// solo lleva una pista que cambia cada día y que únicamente reconoce quien ya tiene la clave pública del destinatario.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'contenido.dart';
import 'sodio.dart';

enum TipoPaquete { directo, canal, acuse }

class Paquete {
  Paquete({
    required this.tipo,
    required this.prioridad,
    required this.creadoMin,
    required this.horas,
    required this.pista,
    required this.acuse,
    required this.carga,
    this.saltos = maxSaltos,
    this.copias = 8,
  });

  factory Paquete.leer(Uint8List b) {
    if (b.length < largoCabecera || b.length > maxTamano) throw const FormatoInvalido('paquete de tamaño inválido');
    final l = Lector(b);
    final marca = l.u8();
    final tipo = marca & 0x0f, prioridad = l.u8();
    if (marca >> 4 != 1 || tipo >= TipoPaquete.values.length || prioridad >= Prioridad.values.length) {
      throw const FormatoInvalido('paquete desconocido');
    }
    final saltos = l.u8(), copias = l.u8();
    return Paquete(
      tipo: TipoPaquete.values[tipo],
      prioridad: Prioridad.values[prioridad],
      saltos: saltos > maxSaltos ? maxSaltos : saltos,
      copias: copias > maxCopias ? maxCopias : copias,
      creadoMin: l.u24(),
      horas: l.u8(),
      pista: l.bytes(8),
      acuse: l.bytes(8),
      carga: l.resto(),
    );
  }

  static const largoCabecera = 24;
  static const maxTamano = 12 * 1024;
  static const maxSaltos = 20;
  static const maxCopias = 32;
  static const maxHoras = 168;

  /// Minuto cero: 1 de enero de 2026. Así la fecha cabe en 3 bytes.
  static final int _origen = DateTime.utc(2026).millisecondsSinceEpoch ~/ 60000;

  static int minutoDe(DateTime d) => d.millisecondsSinceEpoch ~/ 60000 - _origen;

  final TipoPaquete tipo;
  final Prioridad prioridad;

  /// Fecha de creación en minutos. No lleva segundos para no servir de huella.
  final int creadoMin;
  final int horas;
  final Uint8List pista;

  /// Huella del secreto que solo el destinatario conocerá al descifrar.
  final Uint8List acuse;
  final Uint8List carga;

  /// Estos dos cambian en cada teléfono, por eso no entran en el [id].
  final int saltos;
  final int copias;

  /// Nombre del paquete: la huella de su contenido fijo. Si algo cambia, ya es otro paquete.
  late final Uint8List id = Sodio.i.huella([
    tipo.index,
    prioridad.index,
    ...(Escritor()
          ..u24(creadoMin)
          ..u8(horas))
        .listo(),
    ...pista,
    ...acuse,
    ...carga,
  ], n: 12);
  late final String idHex = aHex(id);

  int get venceMin => creadoMin + horas * 60;

  /// Un paquete vale si no ha vencido y si no dice venir del futuro (se tolera un día de reloj desajustado).
  bool vigente(DateTime ahora) {
    final m = minutoDe(ahora);
    return horas > 0 && horas <= maxHoras && creadoMin <= m + 1440 && venceMin >= m;
  }

  Paquete con({int? saltos, int? copias}) => Paquete(
        tipo: tipo,
        prioridad: prioridad,
        creadoMin: creadoMin,
        horas: horas,
        pista: pista,
        acuse: acuse,
        carga: carga,
        saltos: saltos ?? this.saltos,
        copias: copias ?? this.copias,
      );

  Uint8List serializar() => (Escritor()
        ..u8(1 << 4 | tipo.index)
        ..u8(prioridad.index)
        ..u8(saltos)
        ..u8(copias)
        ..u24(creadoMin)
        ..u8(horas)
        ..bytes(pista)
        ..bytes(acuse)
        ..bytes(carga))
      .listo();

  /// Pista del día para una clave (la pública de una persona o la de un canal).
  static Uint8List pistaDe(Uint8List clave, int dia) => Sodio.i.huella([
        ...utf8.encode('synchronichat/pista'),
        ...(Escritor()..u32(dia)).listo(),
      ], clave: clave, n: 8);

  int get dia => creadoMin ~/ 1440;

  static Uint8List huellaAcuse(Uint8List secreto) => Sodio.i.huella(secreto, n: 8);

  /// Acuse de recibo: revela el secreto. Cualquier nodo puede comprobarlo y borrar su copia del mensaje.
  factory Paquete.deAcuse(Paquete original, Uint8List secreto, DateTime ahora) => Paquete(
        tipo: TipoPaquete.acuse,
        prioridad: original.prioridad,
        creadoMin: minutoDe(ahora),
        horas: original.horas,
        pista: Uint8List(8),
        acuse: Uint8List(8),
        carga: unir([original.id, secreto]),
      );
}
