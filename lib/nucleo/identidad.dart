/// Identidad sin servidores: al instalar la app se crean claves en el teléfono y eso es la "cuenta".
library;

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'palabras.dart';
import 'sodio.dart';

/// Quita de un nombre los caracteres invisibles o que invierten el texto, usados para hacerse pasar por otro.
String limpiarNombre(String s, {int maximo = 24}) {
  final limpio = s
      .replaceAll(RegExp('[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return String.fromCharCodes(limpio.runes.take(maximo)).trim();
}

/// Identificador público de una persona: la huella de sus dos claves públicas. No se puede falsificar.
Uint8List idDe(List<int> firmaPub, List<int> dhPub) =>
    Sodio.i.huella([...utf8.encode('synchronichat/id/1'), ...firmaPub, ...dhPub], n: 16);

/// Mi identidad completa, con claves secretas. Solo existe dentro de la base cifrada de este teléfono.
class Identidad {
  Identidad(this.alias, this.firma, this.dh);

  factory Identidad.nueva(String alias) =>
      Identidad(limpiarNombre(alias), Sodio.i.nuevoParFirma(), Sodio.i.nuevoParDh());

  factory Identidad.leer(Uint8List b) {
    final l = Lector(b);
    return Identidad(l.texto(), ParClaves(l.bytes(64), l.bytes(32)), ParClaves(l.bytes(32), l.bytes(32)));
  }

  String alias;
  final ParClaves firma;
  final ParClaves dh;

  late final Uint8List id = idDe(firma.publica, dh.publica);

  Uint8List serializar() =>
      (Escritor()
            ..texto(alias)
            ..bytes(firma.secreta)
            ..bytes(firma.publica)
            ..bytes(dh.secreta)
            ..bytes(dh.publica))
          .listo();
}

/// Clave de recepción que se renueva cada semana. Permite que alguien escriba aunque yo esté apagado
/// y limita el daño si un día roban una clave.
class Preclave {
  Preclave(this.par, this.creada);
  factory Preclave.nueva(DateTime ahora) => Preclave(Sodio.i.nuevoParDh(), segundos(ahora));

  final ParClaves par;
  final int creada;
  late final Uint8List id = idDePreclave(par.publica);

  static Uint8List idDePreclave(List<int> publica) => Sodio.i.huella(publica, n: 4);
}

/// Tarjeta de contacto: lo que se comparte por QR. Va firmada, así que nadie puede cambiarle una letra.
class Tarjeta {
  Tarjeta._(this.alias, this.firmaPub, this.dhPub, this.prePub, this.creada, this.bytes);

  factory Tarjeta.crear(Identidad yo, Preclave pre) {
    final cuerpo =
        (Escritor()
              ..u8(1)
              ..texto(yo.alias)
              ..bytes(yo.firma.publica)
              ..bytes(yo.dh.publica)
              ..bytes(pre.par.publica)
              ..u32(pre.creada))
            .listo();
    return Tarjeta.leer(unir([cuerpo, Sodio.i.firmar(cuerpo, yo.firma.secreta)]));
  }

  /// Lee y comprueba la firma. Si no es válida lanza [FormatoInvalido] y la tarjeta no llega a existir.
  factory Tarjeta.leer(Uint8List b) {
    if (b.length < 64 || b.length > 400) throw const FormatoInvalido('tarjeta de tamaño inválido');
    final cuerpo = Uint8List.sublistView(b, 0, b.length - 64);
    final l = Lector(cuerpo);
    if (l.u8() != 1) throw const FormatoInvalido('versión de tarjeta desconocida');
    final alias = limpiarNombre(l.texto());
    final firmaPub = l.bytes(32), dhPub = l.bytes(32), prePub = l.bytes(32);
    final creada = l.u32();
    if (l.restantes != 0 || !Sodio.i.firmaValida(b.sublist(b.length - 64), cuerpo, firmaPub)) {
      throw const FormatoInvalido('firma de tarjeta inválida');
    }
    return Tarjeta._(alias, firmaPub, dhPub, prePub, creada, Uint8List.fromList(b));
  }

  /// Lee el texto de un código QR.
  factory Tarjeta.deQr(String texto) {
    final t = texto.trim();
    if (!t.startsWith(prefijoQr)) throw const FormatoInvalido('no es un código de Synchronichat');
    try {
      return Tarjeta.leer(base64Url.decode(base64Url.normalize(t.substring(prefijoQr.length))));
    } on FormatException {
      throw const FormatoInvalido('código dañado');
    }
  }

  static const prefijoQr = 'synchronichat:1:';

  final String alias;
  final Uint8List firmaPub;
  final Uint8List dhPub;
  final Uint8List prePub;
  final int creada;
  final Uint8List bytes;

  late final Uint8List id = idDe(firmaPub, dhPub);
  String get idHex => aHex(id);
  String get qr => prefijoQr + base64Url.encode(bytes).replaceAll('=', '');
}

/// Las 4 palabras de una persona, para verificarla por voz. Salen de sus claves públicas pasando por Argon2id:
/// fabricar una identidad falsa con las mismas palabras exigiría unos 17 billones de intentos lentos.
List<String> cuatroPalabras(List<int> firmaPub, List<int> dhPub) {
  final h = Sodio.i.claveDe([...firmaPub, ...dhPub], utf8.encode('synchro/palabras'), n: 16);
  var bits = 0;
  for (var i = 0; i < 6; i++) {
    bits = bits << 8 | h[i];
  }
  return [for (var i = 0; i < 4; i++) palabras[bits >> (37 - 11 * i) & 0x7ff]];
}

/// Compara palabras dictadas sin exigir tildes, mayúsculas ni espacios exactos.
bool mismasPalabras(String escritas, List<String> esperadas) {
  const con = 'áéíóúüñ', sin = 'aeiouun';
  var t = escritas.toLowerCase();
  for (var i = 0; i < con.length; i++) {
    t = t.replaceAll(con[i], sin[i]);
  }
  final lista = t.split(RegExp('[^a-z]+')).where((x) => x.isNotEmpty).toList();
  return lista.length == 4 && [for (var i = 0; i < 4; i++) lista[i] == esperadas[i]].every((x) => x);
}
