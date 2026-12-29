/// Base de datos local. El archivo completo está cifrado (ChaCha20-Poly1305) con una clave que
/// guarda el chip de seguridad del teléfono. Sin esa clave, el archivo es ruido.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'bytes.dart';

/// Copia de un paquete que este teléfono transporta, propia o ajena.
class Guardado {
  Guardado(Row f)
    : id = f['id'] as String,
      datos = f['datos'] as Uint8List,
      propio = f['propio'] == 1,
      copias = f['copias'] as int;
  final String id;
  final Uint8List datos;
  final bool propio;
  final int copias;
}

class Almacen {
  Almacen._(this.bd) {
    bd.execute('PRAGMA foreign_keys = ON');
    // Al borrar, escribe ceros encima para que no se pueda recuperar.
    bd.execute('PRAGMA secure_delete = ON');
    _crear();
  }

  factory Almacen.enMemoria() => Almacen._(sqlite3.openInMemory());

  factory Almacen.abrir(String ruta, Uint8List clave) {
    final bd = sqlite3.open(ruta);
    // Si esta línea no devuelve nada, la biblioteca no sabe cifrar: es preferible no abrir.
    if (bd.select('PRAGMA cipher').isEmpty) {
      bd.close();
      throw StateError('SQLite sin soporte de cifrado');
    }
    bd.execute("PRAGMA key = '${aHex(clave)}'");
    bd.execute('PRAGMA journal_mode = WAL');
    return Almacen._(bd);
  }

  final Database bd;

  void _crear() {
    bd.execute('''
      CREATE TABLE IF NOT EXISTS ajustes(k TEXT PRIMARY KEY, v BLOB);
      CREATE TABLE IF NOT EXISTS preclaves(id TEXT PRIMARY KEY, secreta BLOB, publica BLOB, creada INTEGER);
      CREATE TABLE IF NOT EXISTS contactos(id TEXT PRIMARY KEY, tarjeta BLOB, apodo TEXT, estado INTEGER,
        verificado INTEGER DEFAULT 0, confianza INTEGER DEFAULT 0, lugar BLOB, lugar_en INTEGER DEFAULT 0);
      CREATE TABLE IF NOT EXISTS sesiones(id TEXT PRIMARY KEY, contacto TEXT, estado BLOB, activa INTEGER,
        creada INTEGER);
      CREATE TABLE IF NOT EXISTS grupos(id TEXT PRIMARY KEY, nombre TEXT, admin TEXT, version INTEGER, miembros TEXT);
      CREATE TABLE IF NOT EXISTS canales(id TEXT PRIMARY KEY, nombre TEXT, clave BLOB);
      CREATE TABLE IF NOT EXISTS mensajes(id TEXT PRIMARY KEY, chat TEXT, autor TEXT, mio INTEGER, tipo INTEGER,
        texto TEXT, datos BLOB, creado INTEGER, orden INTEGER, estado INTEGER, prioridad INTEGER, medio TEXT,
        saltos INTEGER, duracion INTEGER, vence INTEGER DEFAULT 0, leido INTEGER DEFAULT 0);
      CREATE INDEX IF NOT EXISTS por_chat ON mensajes(chat, orden);
      CREATE TABLE IF NOT EXISTS envios(paquete TEXT PRIMARY KEY, mensaje TEXT, acuse BLOB, vence INTEGER);
      CREATE INDEX IF NOT EXISTS por_mensaje ON envios(mensaje);
      CREATE TABLE IF NOT EXISTS trozos(archivo TEXT, n INTEGER, datos BLOB, llegado INTEGER, PRIMARY KEY(archivo, n));
      CREATE TABLE IF NOT EXISTS buzon(id TEXT PRIMARY KEY, datos BLOB, propio INTEGER, copias INTEGER,
        prioridad INTEGER, vence INTEGER, llegado INTEGER, de TEXT);
      CREATE TABLE IF NOT EXISTS vistos(id TEXT PRIMARY KEY, vence INTEGER);
      CREATE TABLE IF NOT EXISTS acuses(id TEXT PRIMARY KEY, secreto BLOB, vence INTEGER);
    ''');
  }

  /// Agrupa varios cambios: o se guardan todos, o ninguno.
  T junto<T>(T Function() f) {
    if (!bd.autocommit) return f();
    bd.execute('BEGIN IMMEDIATE');
    try {
      final r = f();
      bd.execute('COMMIT');
      return r;
    } catch (_) {
      bd.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---------- Ajustes ----------

  Uint8List? ajuste(String k) {
    final r = bd.select('SELECT v FROM ajustes WHERE k = ?', [k]);
    return r.isEmpty ? null : r.first['v'] as Uint8List;
  }

  void ponerAjuste(String k, Uint8List v) => bd.execute('INSERT OR REPLACE INTO ajustes VALUES(?, ?)', [k, v]);

  // ---------- Paquetes vistos: la defensa contra repeticiones ----------

  /// Marca un paquete como visto. Devuelve false si ya se conocía.
  bool marcarVisto(String id, int vence) {
    bd.execute('INSERT OR IGNORE INTO vistos VALUES(?, ?)', [id, vence]);
    return bd.updatedRows > 0;
  }

  // ---------- Buzón: mensajes que esperan una oportunidad para seguir su camino ----------

  /// Espacio que este teléfono presta a mensajes de otras personas.
  static const cupoAjeno = 20 * 1024 * 1024;

  /// Espacio máximo por vecino, para que uno solo no llene el buzón.
  static const cupoVecino = 4 * 1024 * 1024;

  int _ocupado(String filtro, [List<Object?> datos = const []]) =>
      bd.select('SELECT COALESCE(SUM(LENGTH(datos)), 0) AS n FROM buzon WHERE propio = 0 $filtro', datos).first['n']
          as int;

  bool guardarPaquete(
    String id,
    Uint8List datos, {
    required bool propio,
    required int copias,
    required int prioridad,
    required int vence,
    required int ahora,
    String de = '',
  }) {
    if (!propio) {
      if (_ocupado('AND de = ?', [de]) + datos.length > cupoVecino) return false;
      // Si falta lugar, salen primero los menos importantes y más antiguos.
      while (_ocupado('') + datos.length > cupoAjeno) {
        final viejo = bd.select(
          'SELECT id FROM buzon WHERE propio = 0 AND prioridad <= ? ORDER BY prioridad, llegado LIMIT 1',
          [prioridad],
        );
        if (viejo.isEmpty) return false;
        borrarPaquete(viejo.first['id'] as String);
      }
    }
    bd.execute('INSERT OR IGNORE INTO buzon VALUES(?, ?, ?, ?, ?, ?, ?, ?)', [
      id,
      datos,
      propio ? 1 : 0,
      copias,
      prioridad,
      vence,
      ahora,
      de,
    ]);
    return true;
  }

  List<Guardado> buzon() => [
    for (final f in bd.select('SELECT * FROM buzon ORDER BY prioridad DESC, propio DESC, llegado LIMIT 500'))
      Guardado(f),
  ];

  Guardado? paquete(String id) {
    final r = bd.select('SELECT * FROM buzon WHERE id = ?', [id]);
    return r.isEmpty ? null : Guardado(r.first);
  }

  void ponerCopias(String id, int copias) => bd.execute('UPDATE buzon SET copias = ? WHERE id = ?', [copias, id]);
  void borrarPaquete(String id) => bd.execute('DELETE FROM buzon WHERE id = ?', [id]);

  ({int propios, int ajenos, int bytesAjenos}) resumenBuzon() {
    final r = bd.select('SELECT COALESCE(SUM(propio), 0) AS p, COUNT(*) AS t FROM buzon').first;
    final p = r['p'] as int;
    return (propios: p, ajenos: (r['t'] as int) - p, bytesAjenos: _ocupado(''));
  }

  void vaciarAjenos() => bd.execute('DELETE FROM buzon WHERE propio = 0');

  // ---------- Acuses ----------

  void guardarAcuse(String id, Uint8List secreto, int vence) =>
      bd.execute('INSERT OR IGNORE INTO acuses VALUES(?, ?, ?)', [id, secreto, vence]);

  Uint8List? acuse(String id) {
    final r = bd.select('SELECT secreto FROM acuses WHERE id = ?', [id]);
    return r.isEmpty ? null : r.first['secreto'] as Uint8List;
  }

  /// Elimina lo vencido. [minuto] y [segundo] son la hora actual en cada unidad.
  void limpiar(int minuto, int segundo) => junto(() {
    for (final t in ['buzon', 'vistos', 'acuses']) {
      bd.execute('DELETE FROM $t WHERE vence < ?', [minuto]);
    }
    bd.execute('DELETE FROM mensajes WHERE vence > 0 AND vence <= ?', [segundo]);
    // Trozos de archivos que nunca se completaron en 8 días.
    bd.execute('DELETE FROM trozos WHERE llegado < ?', [segundo - 8 * 86400]);
  });

  void cerrar() => bd.close();
}
