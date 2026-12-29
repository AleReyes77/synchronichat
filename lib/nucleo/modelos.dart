/// Las piezas que ve la pantalla: contactos, mensajes, grupos y canales.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'compresion.dart';
import 'contenido.dart';
import 'identidad.dart';

/// Camino de un mensaje propio: pendiente -> enRed -> entregado. Los ajenos son "recibido".
enum EstadoMensaje { pendiente, enRed, entregado, recibido, fallido }

/// soloGrupo: alguien que conozco únicamente por estar en un grupo conmigo.
enum EstadoContacto { solicitud, aceptado, revocado, soloGrupo }

DateTime _fecha(Object? s) => DateTime.fromMillisecondsSinceEpoch((s as int) * 1000);

class Contacto {
  Contacto(this.tarjeta, {this.estado = EstadoContacto.aceptado, this.verificado = false});

  Contacto.deFila(Row f)
      : tarjeta = Tarjeta.leer(f['tarjeta'] as Uint8List),
        apodo = f['apodo'] as String?,
        estado = EstadoContacto.values[f['estado'] as int],
        verificado = f['verificado'] == 1,
        confianza = f['confianza'] == 1,
        lugar = f['lugar'] == null ? null : Ubicacion.descomprimir(f['lugar'] as Uint8List),
        lugarEn = f['lugar_en'] as int;

  Tarjeta tarjeta;
  String? apodo;
  EstadoContacto estado;

  /// True si comprobé su identidad en persona (QR) o por voz (4 palabras).
  bool verificado;

  /// Recibe mis alertas SOS.
  bool confianza = false;
  Ubicacion? lugar;
  int lugarEn = 0;

  String get id => tarjeta.idHex;
  String get nombre => (apodo?.isNotEmpty ?? false) ? apodo! : (tarjeta.alias.isEmpty ? 'Sin nombre' : tarjeta.alias);
  String get chat => 'c:$id';
}

class Mensaje {
  Mensaje.deFila(Row f)
      : id = f['id'] as String,
        chat = f['chat'] as String,
        autor = f['autor'] as String,
        mio = f['mio'] == 1,
        tipo = Tipo.values[f['tipo'] as int],
        texto = f['texto'] as String,
        datos = f['datos'] as Uint8List?,
        creado = _fecha(f['creado']),
        estado = EstadoMensaje.values[f['estado'] as int],
        prioridad = Prioridad.values[f['prioridad'] as int],
        medio = f['medio'] as String?,
        saltos = f['saltos'] as int,
        duracion = f['duracion'] as int,
        leido = f['leido'] == 1;

  final String id;
  final String chat;
  final String autor;
  final bool mio;
  final Tipo tipo;
  final String texto;
  final Uint8List? datos;
  final DateTime creado;
  final EstadoMensaje estado;
  final Prioridad prioridad;

  /// Por dónde llegó el último tramo (bluetooth, wifi o radio). Null si no se guarda el historial de rutas.
  final String? medio;
  final int saltos;
  final int duracion;
  final bool leido;

  Ubicacion? get ubicacion =>
      (tipo == Tipo.ubicacion || tipo == Tipo.sos || tipo == Tipo.aSalvo) && datos?.length == 8
          ? Ubicacion.descomprimir(datos!)
          : null;
}

class Grupo {
  Grupo(this.id, this.nombre, this.admin, this.version, this.miembros);

  Grupo.deFila(Row f)
      : id = f['id'] as String,
        nombre = f['nombre'] as String,
        admin = f['admin'] as String,
        version = f['version'] as int,
        miembros = (f['miembros'] as String).split(',').where((x) => x.isNotEmpty).toList();

  final String id;
  String nombre;

  /// Solo quien creó el grupo puede cambiar sus miembros.
  final String admin;
  int version;
  List<String> miembros;
  String get chat => 'g:$id';
}

class CanalPublico {
  const CanalPublico(this.id, this.nombre, this.clave);
  final String id;
  final String nombre;
  final Uint8List clave;
  String get chat => 'k:$id';
}

/// Renglón de la lista de conversaciones.
class ResumenChat {
  const ResumenChat(this.chat, this.titulo, this.ultimo, this.sinLeer, {this.contacto});
  final String chat;
  final String titulo;
  final Mensaje? ultimo;
  final int sinLeer;
  final Contacto? contacto;
}
