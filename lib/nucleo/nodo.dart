/// Une todo: identidad, contactos, cifrado, base de datos y red. Es lo único que usa la pantalla.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'almacen.dart';
import 'bytes.dart';
import 'compresion.dart';
import 'contenido.dart';
import 'enrutador.dart';
import 'identidad.dart';
import 'modelos.dart';
import 'paquete.dart';
import 'sesion.dart';
import 'sodio.dart';
import 'transporte.dart';

/// Error que se le puede mostrar tal cual a la persona.
class Aviso implements Exception {
  const Aviso(this.texto);
  final String texto;
  @override
  String toString() => texto;
}

class Nodo {
  Nodo(this.almacen, {Reloj? reloj}) : _reloj = reloj ?? DateTime.now {
    red = Enrutador(
      almacen: almacen,
      reloj: _reloj,
      pistasMias: _pistasMias,
      pistasCanales: _pistasCanales,
      entregar: _entregar,
      alEnRed: _alEnRed,
      alEntregado: _alEntregado,
      alCambiar: _avisar,
      miTarjetaVisible: () => visible ? miTarjeta : null,
      alVerCercano: (_) => _avisar(),
    );
    final guardada = almacen.ajuste('identidad');
    if (guardada != null) yo = Identidad.leer(guardada);
    for (final f in almacen.bd.select('SELECT * FROM contactos')) {
      _recordar(Contacto.deFila(f));
    }
    for (final f in almacen.bd.select('SELECT * FROM canales')) {
      canales.add(CanalPublico(f['id'] as String, f['nombre'] as String, f['clave'] as Uint8List));
    }
    red.retransmitir = opcion('retransmitir');
  }

  final Almacen almacen;
  final Reloj _reloj;
  late final Enrutador red;
  Identidad? yo;
  final Map<String, Contacto> contactos = {};
  final Map<String, String> _porDh = {};
  final List<CanalPublico> canales = [];
  final Random _azar = Random.secure();
  final StreamController<void> _cambios = StreamController.broadcast(sync: false);

  /// Avisa a la pantalla que algo cambió.
  Stream<void> get cambios => _cambios.stream;

  /// Llega un mensaje nuevo: lo usa la app para mostrar la notificación.
  void Function(Mensaje m, String titulo)? alLlegar;

  /// Pide la posición al GPS. La pone la app; en las pruebas se simula.
  Future<Ubicacion?> Function()? ubicar;

  static const maxArchivo = 512 * 1024;
  static const _trozo = 8 * 1024;
  static const nombreCanalSos = 'sos';

  /// Topes para que un desconocido no pueda llenar el teléfono.
  static const maxSolicitudes = 50, maxMensajesSolicitud = 50, maxMensajesCanal = 1000, maxSesiones = 20;

  void _avisar() {
    if (!_cambios.isClosed) _cambios.add(null);
  }

  int get _ahora => segundos(_reloj());
  String get miId => yo == null ? '' : aHex(yo!.id);

  bool conectadoPorWifi(String idVecino) => red.vecinos[idVecino]?.medios.contains(Medio.wifi) ?? false;

  // ---------- Opciones de privacidad ----------

  static const _porDefecto = {
    'retransmitir': true, // Ayudar a transportar mensajes de otros.
    'visible': false, // Aparecer en "Personas cerca".
    'rutas': true, // Guardar por dónde llegó cada mensaje.
    'segura': true, // Impedir capturas de pantalla.
    'bloqueo': false, // Pedir huella o PIN al abrir.
    'oirSos': true, // Escuchar el canal abierto de emergencias.
    'segundoPlano': true, // Seguir funcionando con la app cerrada.
  };

  bool opcion(String k) => almacen.ajuste('op.$k')?.first == 1 || (almacen.ajuste('op.$k') == null && _porDefecto[k]!);

  void ponerOpcion(String k, bool v) {
    almacen.ponerAjuste('op.$k', Uint8List.fromList([v ? 1 : 0]));
    if (k == 'retransmitir') {
      red.retransmitir = v;
      if (!v) almacen.vaciarAjenos();
    }
    red.anunciarme();
    _avisar();
  }

  bool get visible => yo != null && opcion('visible');

  // ---------- Identidad ----------

  void crearIdentidad(String alias) {
    if (yo != null) return;
    final nombre = limpiarNombre(alias);
    if (nombre.isEmpty) throw const Aviso('Escribe un nombre para continuar.');
    final nueva = Identidad.nueva(nombre);
    almacen.ponerAjuste('identidad', nueva.serializar());
    yo = nueva;
    _pistas = null;
    unawaited(unirseACanal(nombreCanalSos));
    red.anunciarme();
    _avisar();
  }

  void cambiarAlias(String alias) {
    final nombre = limpiarNombre(alias);
    if (nombre.isEmpty) throw const Aviso('El nombre no puede quedar vacío.');
    yo!.alias = nombre;
    almacen.ponerAjuste('identidad', yo!.serializar());
    _repartirPerfil();
    red.anunciarme();
    _avisar();
  }

  Preclave _preclave() {
    final f = almacen.bd.select('SELECT * FROM preclaves ORDER BY creada DESC LIMIT 1');
    if (f.isNotEmpty) {
      final p = _preDeFila(f.first);
      if (_ahora - p.creada < 7 * 86400) return p;
    }
    final nueva = Preclave.nueva(_reloj());
    almacen.bd.execute('INSERT INTO preclaves VALUES(?, ?, ?, ?)', [
      aHex(nueva.id),
      nueva.par.secreta,
      nueva.par.publica,
      nueva.creada,
    ]);
    // Las claves de hace más de 90 días se destruyen: lo que se cifró con ellas ya no se puede abrir.
    almacen.bd.execute('DELETE FROM preclaves WHERE creada < ?', [_ahora - 90 * 86400]);
    if (f.isNotEmpty) scheduleMicrotask(_repartirPerfil);
    return nueva;
  }

  static Preclave _preDeFila(Map<String, Object?> f) =>
      Preclave(ParClaves(f['secreta'] as Uint8List, f['publica'] as Uint8List), f['creada'] as int);

  Preclave? _buscarPreclave(Uint8List id) {
    final f = almacen.bd.select('SELECT * FROM preclaves WHERE id = ?', [aHex(id)]);
    return f.isEmpty ? null : _preDeFila(f.first);
  }

  /// Mi tarjeta de contacto vigente, la que se muestra como QR.
  Tarjeta get miTarjeta => Tarjeta.crear(yo!, _preclave());

  void _repartirPerfil() {
    if (yo == null) return;
    for (final c in contactos.values.where((c) => c.estado == EstadoContacto.aceptado).toList()) {
      _enviarA(c, Tipo.perfil, Sodio.i.aleatorio(8), miTarjeta.bytes);
    }
  }

  static Future<List<String>> palabrasDe(Tarjeta t) {
    final a = t.firmaPub, b = t.dhPub;
    return Isolate.run(() => cuatroPalabras(a, b));
  }

  // ---------- Contactos ----------

  void _recordar(Contacto c) {
    contactos[c.id] = c;
    _porDh[aHex(c.tarjeta.dhPub)] = c.id;
  }

  void guardarContacto(Contacto c) {
    almacen.bd.execute(
      'INSERT OR REPLACE INTO contactos(id, tarjeta, apodo, estado, verificado, confianza, lugar, lugar_en) '
      'VALUES(?, ?, ?, ?, ?, ?, ?, ?)',
      [
        c.id,
        c.tarjeta.bytes,
        c.apodo,
        c.estado.index,
        c.verificado ? 1 : 0,
        c.confianza ? 1 : 0,
        c.lugar?.comprimir(),
        c.lugarEn,
      ],
    );
    _recordar(c);
    _avisar();
  }

  /// Agrega a alguien desde su tarjeta. [enPersona] es true cuando se escaneó su QR cara a cara.
  Contacto agregarContacto(Tarjeta t, {required bool enPersona}) {
    if (t.idHex == miId) throw const Aviso('Ese código es el tuyo.');
    final previo = contactos[t.idHex];
    final c = previo ?? Contacto(t);
    if (t.creada >= c.tarjeta.creada) c.tarjeta = t;
    c
      ..estado = EstadoContacto.aceptado
      ..verificado = c.verificado || enPersona;
    guardarContacto(c);
    _enviarA(c, Tipo.perfil, Sodio.i.aleatorio(8), miTarjeta.bytes);
    return c;
  }

  Future<bool> verificarPorVoz(Contacto c, String dictadas) async {
    final ok = mismasPalabras(dictadas, await palabrasDe(c.tarjeta));
    if (ok) {
      c.verificado = true;
      guardarContacto(c);
    }
    return ok;
  }

  /// Rompe la confianza: avisa, destruye las claves compartidas y deja de aceptar sus mensajes.
  void revocar(Contacto c) {
    if (c.estado == EstadoContacto.aceptado) _enviarA(c, Tipo.despedida, Sodio.i.aleatorio(8), Uint8List(0));
    almacen.bd.execute('DELETE FROM sesiones WHERE contacto = ?', [c.id]);
    c
      ..estado = EstadoContacto.revocado
      ..verificado = false
      ..confianza = false
      ..lugar = null;
    guardarContacto(c);
  }

  // ---------- Pistas: cómo reconozco lo que es para mí ----------

  (int, Set<String>)? _pistas;
  (int, Set<String>)? _pistasK;

  int get _hoy => Paquete.minutoDe(_reloj()) ~/ 1440;

  static Set<String> _pistasDe(Uint8List clave, int hoy) => {
    for (var d = hoy - 7; d <= hoy + 1; d++) aHex(Paquete.pistaDe(clave, d)),
  };

  Set<String> _pistasMias() {
    if (yo == null) return const {};
    final hoy = _hoy;
    if (_pistas?.$1 != hoy) _pistas = (hoy, _pistasDe(yo!.dh.publica, hoy));
    return _pistas!.$2;
  }

  Set<String> _pistasCanales() {
    final hoy = _hoy;
    if (_pistasK?.$1 != hoy) _pistasK = (hoy, {for (final c in canales) ..._pistasDe(c.clave, hoy)});
    return _pistasK!.$2;
  }

  // ---------- Enviar ----------

  Mensaje enviarTexto(
    String chat,
    String texto, {
    Prioridad prioridad = Prioridad.normal,
    Duration duracion = Duration.zero,
  }) {
    final t = texto.trim();
    if (t.isEmpty) throw const Aviso('El mensaje está vacío.');
    if (utf8.encode(t).length > maxTexto) throw const Aviso('El mensaje es demasiado largo. Divídelo en partes.');
    return _publicar(chat, Tipo.texto, comprimirTexto(t), texto: t, prioridad: prioridad, duracion: duracion.inSeconds);
  }

  Mensaje enviarUbicacion(String chat, Ubicacion u, {Uint8List? id}) =>
      _publicar(chat, Tipo.ubicacion, u.comprimir(), datos: u.comprimir(), texto: 'Ubicación', id: id, horas: 24);

  /// Manda un archivo o una nota de voz en trozos. Cada trozo puede viajar por un camino distinto.
  Mensaje enviarArchivo(String chat, String nombre, Uint8List datos, {bool voz = false, int segundosVoz = 0}) {
    if (chat.startsWith('k:')) throw const Aviso('Los canales públicos solo aceptan texto y ubicación.');
    if (datos.isEmpty) throw const Aviso('El archivo está vacío.');
    if (datos.length > maxArchivo) throw const Aviso('El archivo pasa de 512 KB, el máximo para la red.');
    final total = (datos.length / _trozo).ceil();
    final id = Sodio.i.aleatorio(8);
    final ficha =
        (Escritor()
              ..texto(limpiarNombre(nombre, maximo: 80))
              ..u32(datos.length)
              ..bytes(Sodio.i.huella(datos, n: 16))
              ..u16(total)
              ..u8(segundosVoz.clamp(0, 255)))
            .listo();
    return almacen.junto(() {
      final m = _publicar(
        chat,
        voz ? Tipo.voz : Tipo.archivo,
        ficha,
        datos: datos,
        texto: voz ? '$segundosVoz' : nombre,
        id: id,
      );
      for (var n = 0; n < total; n++) {
        final parte = datos.sublist(n * _trozo, min(datos.length, (n + 1) * _trozo));
        final cuerpo =
            (Escritor()
                  ..bytes(id)
                  ..u16(n)
                  ..bytes(parte))
                .listo();
        _despachar(chat, Tipo.trozo, Sodio.i.aleatorio(8), cuerpo, Prioridad.normal, 0, 72, m.id);
      }
      return m;
    });
  }

  /// Guarda el mensaje en la conversación y lo pone en camino.
  Mensaje _publicar(
    String chat,
    Tipo tipo,
    Uint8List cuerpo, {
    String texto = '',
    Uint8List? datos,
    Prioridad prioridad = Prioridad.normal,
    int duracion = 0,
    int horas = Paquete.maxHoras,
    Uint8List? id,
  }) {
    final idM = id ?? Sodio.i.aleatorio(8);
    final clave = 'yo:${aHex(idM)}';
    return almacen.junto(() {
      // Si es una actualización (SOS o ubicación en vivo), la versión anterior ya no debe viajar.
      for (final f in almacen.bd.select('SELECT paquete FROM envios WHERE mensaje = ?', [clave])) {
        almacen.borrarPaquete(f['paquete'] as String);
      }
      almacen.bd.execute('DELETE FROM envios WHERE mensaje = ?', [clave]);
      _insertar(
        clave,
        chat,
        miId,
        mio: true,
        tipo: tipo,
        texto: texto,
        datos: datos,
        creado: _ahora,
        estado: EstadoMensaje.pendiente,
        prioridad: prioridad,
        duracion: duracion,
        vence: duracion > 0 ? _ahora + duracion : 0,
      );
      _despachar(chat, tipo, idM, cuerpo, prioridad, duracion, horas, clave);
      _avisar();
      return mensaje(clave)!;
    });
  }

  void _insertar(
    String id,
    String chat,
    String autor, {
    required bool mio,
    required Tipo tipo,
    required String texto,
    required int creado,
    required EstadoMensaje estado,
    Uint8List? datos,
    Prioridad prioridad = Prioridad.normal,
    String? medio,
    int saltos = 0,
    int duracion = 0,
    int vence = 0,
    bool leido = false,
  }) {
    almacen.bd.execute('INSERT OR REPLACE INTO mensajes VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [
      id,
      chat,
      autor,
      mio ? 1 : 0,
      tipo.index,
      texto,
      datos,
      creado,
      _reloj().millisecondsSinceEpoch,
      estado.index,
      prioridad.index,
      medio,
      saltos,
      duracion,
      vence,
      mio || leido ? 1 : 0,
    ]);
  }

  /// Reparte el contenido entre los destinatarios del chat, cifrado por separado para cada uno.
  void _despachar(
    String chat,
    Tipo tipo,
    Uint8List id,
    Uint8List cuerpo,
    Prioridad prioridad,
    int duracion,
    int horas,
    String? mensajeId,
  ) {
    if (chat.startsWith('k:')) {
      _enviarACanal(canales.firstWhere((c) => c.chat == chat), tipo, id, cuerpo, prioridad, duracion, horas, mensajeId);
      return;
    }
    final g = chat.startsWith('g:') ? grupo(chat.substring(2)) : null;
    final destinos = g == null ? [chat.substring(2)] : g.miembros.where((m) => m != miId);
    for (final d in destinos) {
      final c = contactos[d];
      if (c == null || c.estado == EstadoContacto.revocado) {
        if (g == null) throw const Aviso('Este contacto está revocado.');
        continue;
      }
      _enviarA(
        c,
        tipo,
        id,
        cuerpo,
        grupo: g == null ? null : deHex(g.id),
        prioridad: prioridad,
        duracion: duracion,
        horas: horas,
        mensajeId: mensajeId,
      );
    }
  }

  int _saltosAlAzar() => Paquete.maxSaltos - _azar.nextInt(7);

  void _enviarA(
    Contacto c,
    Tipo tipo,
    Uint8List id,
    Uint8List cuerpo, {
    Uint8List? grupo,
    Prioridad prioridad = Prioridad.normal,
    int duracion = 0,
    int horas = Paquete.maxHoras,
    String? mensajeId,
  }) {
    var s = _sesionPara(c);
    if (s == null) {
      s = Sesion.iniciar(yo!, c.tarjeta);
      _guardarSesion(s, c.id);
      // Una sesión nueva empieza siempre presentándome, para que la otra persona sepa quién soy.
      if (tipo != Tipo.perfil) {
        _enviarA(c, Tipo.perfil, Sodio.i.aleatorio(8), miTarjeta.bytes);
        s = _sesionPara(c)!;
      }
    }
    final saltos = _saltosAlAzar(), minuto = Paquete.minutoDe(_reloj());
    final claro = Contenido(tipo, id, _ahora, cuerpo, grupo: grupo, duracion: duracion, saltosInicio: saltos);
    final sellado = s.sellar(claro.serializar());
    _guardarSesion(s, c.id, tocar: false);
    final p = Paquete(
      tipo: TipoPaquete.directo,
      prioridad: prioridad,
      creadoMin: minuto,
      horas: horas,
      pista: Paquete.pistaDe(c.tarjeta.dhPub, minuto ~/ 1440),
      acuse: Paquete.huellaAcuse(sellado.secretoAcuse),
      carga: sellado.carga,
      saltos: saltos,
      copias: prioridad == Prioridad.normal ? 8 : 16,
    );
    _anotarEnvio(p, mensajeId);
    red.enviarPropio(p);
  }

  void _anotarEnvio(Paquete p, String? mensajeId) {
    if (mensajeId == null) return;
    almacen.bd.execute('INSERT INTO envios VALUES(?, ?, ?, ?)', [p.idHex, mensajeId, p.acuse, p.venceMin]);
  }

  Sesion? _sesionPara(Contacto c) {
    for (final f in almacen.bd.select(
      'SELECT estado FROM sesiones WHERE contacto = ? ORDER BY activa DESC, creada DESC',
      [c.id],
    )) {
      final s = Sesion.leer(f['estado'] as Uint8List);
      if (s.puedeEnviar) return s;
    }
    return null;
  }

  /// [tocar] marca la sesión como la más reciente. Se hace al crearla y al recibir, que prueba que la otra persona la tiene.
  void _guardarSesion(Sesion s, String contacto, {bool tocar = true}) {
    final id = aHex(s.id);
    almacen.bd.execute('INSERT OR IGNORE INTO sesiones VALUES(?, ?, ?, ?, ?)', [
      id,
      contacto,
      Uint8List(0),
      0,
      _reloj().millisecondsSinceEpoch,
    ]);
    almacen.bd.execute('UPDATE sesiones SET estado = ?, contacto = ? WHERE id = ?', [s.serializar(), contacto, id]);
    if (tocar) {
      almacen.bd.execute('UPDATE sesiones SET activa = ? WHERE id = ?', [_reloj().millisecondsSinceEpoch, id]);
    }
    almacen.bd.execute(
      'DELETE FROM sesiones WHERE contacto = ? AND id NOT IN '
      '(SELECT id FROM sesiones WHERE contacto = ? ORDER BY activa DESC, creada DESC LIMIT ?)',
      [contacto, contacto, maxSesiones],
    );
  }

  // ---------- Recibir ----------

  /// La red encontró un paquete con una pista mía. Devuelve el secreto del acuse si se pudo abrir.
  Uint8List? _entregar(Paquete p, Medio medio) {
    if (yo == null) return null;
    try {
      return almacen.junto(() {
        if (p.tipo == TipoPaquete.canal) {
          _entregarDeCanal(p, medio);
          return null;
        }
        final (abierto, sesion) = _abrirDirecto(p.carga) ?? (null, null);
        if (abierto == null || sesion == null) return null;
        final dh = aHex(sesion.dhAjena);
        final quien = _porDh[dh] ?? 'dh$dh';
        if (contactos[quien]?.estado == EstadoContacto.revocado) return null;
        if (_demasiadosSinPresentar(quien)) return null;
        _guardarSesion(sesion, quien);
        _procesar(Contenido.leer(abierto.claro), quien, dh, p, medio);
        return abierto.secretoAcuse;
      });
    } on Exception catch (e) {
      red.anotar('Mensaje rechazado: $e');
      return null;
    }
  }

  (Abierto, Sesion)? _abrirDirecto(Uint8List carga) {
    final propuesta = Sesion.idPropuesta(carga);
    if (propuesta != null) {
      final f = almacen.bd.select('SELECT estado FROM sesiones WHERE id = ?', [aHex(propuesta)]);
      final s = f.isEmpty ? Sesion.responder(yo!, _buscarPreclave, carga) : Sesion.leer(f.first['estado'] as Uint8List);
      final a = s?.abrir(carga);
      return a == null ? null : (a, s!);
    }
    for (final f in almacen.bd.select('SELECT estado FROM sesiones ORDER BY activa DESC')) {
      final s = Sesion.leer(f['estado'] as Uint8List);
      final a = s.abrir(carga);
      if (a != null) return (a, s);
    }
    return null;
  }

  void _procesar(Contenido c, String quien, String dh, Paquete p, Medio medio) {
    final contacto = contactos[quien];
    if (c.tipo == Tipo.perfil) {
      _llegoPerfil(Tarjeta.leer(c.cuerpo), quien, dh);
      return;
    }
    if (c.tipo == Tipo.despedida) {
      almacen.bd.execute('DELETE FROM sesiones WHERE contacto = ?', [quien]);
      if (contacto != null) {
        contacto
          ..verificado = false
          ..confianza = false;
        guardarContacto(contacto);
      }
      return;
    }
    if (c.tipo == Tipo.grupo) {
      _llegoGrupo(c, contacto);
      return;
    }
    var chat = 'c:$quien';
    if (c.grupo != null) {
      final g = grupo(aHex(c.grupo!));
      if (g == null || !g.miembros.contains(quien)) throw const FormatoInvalido('no pertenece al grupo');
      chat = g.chat;
    } else if (contacto?.estado == EstadoContacto.soloGrupo) {
      // Me escribe en privado alguien que solo conocía por un grupo: pasa a ser una solicitud.
      contacto!.estado = EstadoContacto.solicitud;
      guardarContacto(contacto);
    }
    _guardarRecibido(c, chat, quien, p, medio);
  }

  /// Quien escribe sin mandar su tarjeta queda anotado como "dh" y su clave. Se admiten pocos a la vez,
  /// para que nadie llene el teléfono fabricando identidades.
  bool _demasiadosSinPresentar(String quien) {
    if (!quien.startsWith('dh')) return false;
    final otros = almacen.bd.select(
      "SELECT COUNT(DISTINCT contacto) AS n FROM sesiones WHERE contacto LIKE 'dh%' AND contacto <> ?",
      [quien],
    );
    return (otros.first['n'] as int) >= maxSolicitudes;
  }

  /// Quien todavía no es mi contacto puede escribir, pero poco.
  void _limitarSolicitud(String chat, String autor) {
    final estado = contactos[autor]?.estado;
    if (chat[0] != 'c' || estado == EstadoContacto.aceptado) return;
    final n = almacen.bd.select('SELECT COUNT(*) AS n FROM mensajes WHERE chat = ?', [chat]).first['n'] as int;
    if (n >= maxMensajesSolicitud) throw const FormatoInvalido('la solicitud ya tiene demasiados mensajes');
  }

  void _guardarRecibido(Contenido c, String chat, String autor, Paquete p, Medio medio) {
    final id = '$autor:${aHex(c.idMensaje)}';
    if (c.tipo == Tipo.trozo) {
      _llegoTrozo(c.cuerpo, autor);
      return;
    }
    _limitarSolicitud(chat, autor);
    final previo = mensaje(id);
    // Una actualización solo reemplaza a la anterior si es más nueva.
    if (previo != null && segundos(previo.creado) >= c.creado) return;
    var texto = '';
    Uint8List? datos;
    switch (c.tipo) {
      case Tipo.texto:
        texto = descomprimirTexto(c.cuerpo);
      case Tipo.ubicacion || Tipo.sos || Tipo.aSalvo:
        final l = Lector(c.cuerpo);
        datos = l.bytes(8);
        texto = l.restantes > 0 ? descomprimirTexto(l.resto()) : 'Ubicación';
        final contacto = contactos[autor], lugar = Ubicacion.descomprimir(datos);
        if (contacto != null && lugar.valida) {
          contacto
            ..lugar = lugar
            ..lugarEn = min(c.creado, _ahora);
          guardarContacto(contacto);
        }
      case Tipo.archivo || Tipo.voz:
        final l = Lector(c.cuerpo);
        texto = limpiarNombre(l.texto(), maximo: 80);
        l.bytes(22);
        if (c.tipo == Tipo.voz) texto = '${l.u8()}';
        almacen.ponerAjuste('ficha.$id', c.cuerpo);
      case Tipo.trozo || Tipo.grupo || Tipo.perfil || Tipo.despedida:
        return;
    }
    final guardarRuta = opcion('rutas');
    _insertar(
      id,
      chat,
      autor,
      mio: false,
      tipo: c.tipo,
      texto: texto,
      datos: datos,
      creado: min(c.creado, _ahora),
      estado: EstadoMensaje.recibido,
      prioridad: p.prioridad,
      medio: guardarRuta ? medio.name : null,
      saltos: guardarRuta ? (c.saltosInicio - p.saltos + 1).clamp(1, Paquete.maxSaltos) : 0,
      duracion: c.duracion,
      // La ubicación en vivo se actualiza sola: no vuelve a contar como mensaje sin leer.
      leido: c.tipo == Tipo.ubicacion && (previo?.leido ?? false),
    );
    if (c.tipo == Tipo.archivo || c.tipo == Tipo.voz) _armarArchivo(id);
    if (previo == null || c.tipo == Tipo.aSalvo) {
      final m = mensaje(id)!;
      final visibleYa = contactos.containsKey(autor) || chat.startsWith('k:');
      if (visibleYa) scheduleMicrotask(() => alLlegar?.call(m, tituloDe(chat)));
    }
    _avisar();
  }

  void _llegoPerfil(Tarjeta t, String quien, String dh) {
    // La tarjeta debe ser de quien tiene la clave con la que se cifró: así nadie presenta la de otro.
    if (aHex(t.dhPub) != dh) throw const FormatoInvalido('la tarjeta no es de quien la envía');
    final previo = contactos[t.idHex];
    if (previo == null &&
        contactos.values.where((c) => c.estado == EstadoContacto.solicitud).length >= maxSolicitudes) {
      throw const FormatoInvalido('demasiadas solicitudes pendientes');
    }
    final c = previo ?? Contacto(t, estado: EstadoContacto.solicitud);
    if (t.creada >= c.tarjeta.creada) c.tarjeta = t;
    guardarContacto(c);
    if (quien != c.id) {
      almacen.bd.execute('UPDATE sesiones SET contacto = ? WHERE contacto = ?', [c.id, quien]);
      almacen.bd.execute('UPDATE mensajes SET chat = ?, autor = ? WHERE chat = ?', [c.chat, c.id, 'c:$quien']);
    }
    if (previo == null) red.anotar('Solicitud de contacto nueva');
  }

  // ---------- Archivos ----------

  void _llegoTrozo(Uint8List cuerpo, String autor) {
    final e = contactos[autor]?.estado;
    if (e != EstadoContacto.aceptado && e != EstadoContacto.soloGrupo) return;
    final l = Lector(cuerpo);
    final id = '$autor:${aHex(l.bytes(8))}', n = l.u16();
    if (n >= maxArchivo ~/ _trozo || l.restantes > _trozo) throw const FormatoInvalido('trozo inválido');
    final usado = almacen.bd.select('SELECT COUNT(*) AS n FROM trozos').first['n'] as int;
    if (usado > 4000) return;
    almacen.bd.execute('INSERT OR IGNORE INTO trozos VALUES(?, ?, ?, ?)', [id, n, l.resto(), _ahora]);
    _armarArchivo(id);
    _avisar();
  }

  /// Si ya llegaron todos los trozos, une el archivo y comprueba su huella.
  void _armarArchivo(String id) {
    final ficha = almacen.ajuste('ficha.$id');
    if (ficha == null) return;
    final l = Lector(ficha)..texto();
    final tamano = l.u32(), huella = l.bytes(16), total = l.u16();
    final partes = almacen.bd.select('SELECT datos FROM trozos WHERE archivo = ? ORDER BY n', [id]);
    if (partes.length < total) return;
    final datos = unir([for (final f in partes) f['datos'] as Uint8List]);
    if (datos.length == tamano && Sodio.i.iguales(Sodio.i.huella(datos, n: 16), huella)) {
      almacen.bd.execute('UPDATE mensajes SET datos = ? WHERE id = ?', [datos, id]);
    }
    almacen.bd.execute('DELETE FROM trozos WHERE archivo = ?', [id]);
    almacen.bd.execute('DELETE FROM ajustes WHERE k = ?', ['ficha.$id']);
  }

  // ---------- Grupos privados ----------

  Grupo? grupo(String id) {
    final f = almacen.bd.select('SELECT * FROM grupos WHERE id = ?', [id]);
    return f.isEmpty ? null : Grupo.deFila(f.first);
  }

  static const maxMiembros = 16;

  Grupo crearGrupo(String nombre, List<String> miembros) {
    final n = limpiarNombre(nombre, maximo: 40);
    if (n.isEmpty) throw const Aviso('Ponle un nombre al grupo.');
    if (miembros.isEmpty) throw const Aviso('Elige al menos una persona.');
    if (miembros.length >= maxMiembros) throw const Aviso('Un grupo admite hasta 16 personas.');
    final g = Grupo(aHex(Sodio.i.aleatorio(8)), n, miId, 1, [miId, ...miembros]);
    _guardarGrupo(g);
    _repartirGrupo(g, g.miembros);
    return g;
  }

  void cambiarMiembros(Grupo g, List<String> miembros) {
    if (g.admin != miId) throw const Aviso('Solo quien creó el grupo puede cambiar sus miembros.');
    if (miembros.length >= maxMiembros) throw const Aviso('Un grupo admite hasta 16 personas.');
    final antes = g.miembros;
    g
      ..miembros = [miId, ...miembros]
      ..version = g.version + 1;
    _guardarGrupo(g);
    // También se avisa a quien sale, para que su app deje de mostrar el grupo.
    _repartirGrupo(g, {...antes, ...g.miembros});
  }

  void _guardarGrupo(Grupo g) {
    almacen.bd.execute('INSERT OR REPLACE INTO grupos VALUES(?, ?, ?, ?, ?)', [
      g.id,
      g.nombre,
      g.admin,
      g.version,
      g.miembros.join(','),
    ]);
    _avisar();
  }

  void _repartirGrupo(Grupo g, Iterable<String> destinos) {
    final e = Escritor()
      ..u16(g.version)
      ..texto(g.nombre)
      ..u8(g.miembros.length);
    for (final m in g.miembros) {
      e.conLargo((m == miId ? miTarjeta : contactos[m]!.tarjeta).bytes);
    }
    final cuerpo = e.listo();
    for (final d in destinos.where((d) => d != miId)) {
      final c = contactos[d];
      if (c != null && c.estado != EstadoContacto.revocado) {
        _enviarA(c, Tipo.grupo, Sodio.i.aleatorio(8), cuerpo, grupo: deHex(g.id));
      }
    }
  }

  void _llegoGrupo(Contenido c, Contacto? de) {
    if (c.grupo == null || de == null) return;
    final id = aHex(c.grupo!), previo = grupo(id);
    // Un grupo nuevo solo lo puede traer un contacto aceptado; un cambio, solo quien lo creó.
    if (previo == null ? de.estado != EstadoContacto.aceptado : previo.admin != de.id) return;
    final l = Lector(c.cuerpo);
    final version = l.u16(), nombre = limpiarNombre(l.texto(), maximo: 40), cuantos = l.u8();
    if (previo != null && version <= previo.version) return;
    if (cuantos > maxMiembros) throw const FormatoInvalido('grupo demasiado grande');
    final miembros = <String>[];
    for (var i = 0; i < cuantos; i++) {
      final t = Tarjeta.leer(l.conLargo());
      miembros.add(t.idHex);
      if (t.idHex != miId && !contactos.containsKey(t.idHex)) {
        guardarContacto(Contacto(t, estado: EstadoContacto.soloGrupo));
      }
    }
    if (!miembros.contains(de.id)) return;
    if (!miembros.contains(miId)) {
      almacen.bd.execute('DELETE FROM grupos WHERE id = ?', [id]);
      _avisar();
      return;
    }
    _guardarGrupo(Grupo(id, nombre, de.id, version, miembros));
  }

  // ---------- Canales públicos ----------

  /// Quien conoce el nombre (y la contraseña, si tiene) calcula la misma clave y puede leer el canal.
  Future<CanalPublico> unirseACanal(String nombre, {String contrasena = ''}) async {
    final n = limpiarNombre(nombre.replaceAll('#', ''), maximo: 30).toLowerCase();
    if (n.isEmpty) throw const Aviso('Escribe el nombre del canal.');
    final secreto = utf8.encode('$n\n$contrasena');
    final clave = await Isolate.run(() => Sodio.i.claveDe(secreto, utf8.encode('synchro/canales!')));
    final id = aHex(Sodio.i.huella(clave, n: 8));
    final previo = canales.where((c) => c.id == id).firstOrNull;
    if (previo != null) return previo;
    final c = CanalPublico(id, n, clave);
    almacen.bd.execute('INSERT OR REPLACE INTO canales VALUES(?, ?, ?)', [id, n, clave]);
    canales.add(c);
    _pistasK = null;
    _avisar();
    return c;
  }

  void salirDeCanal(CanalPublico c) {
    almacen.bd.execute('DELETE FROM canales WHERE id = ?', [c.id]);
    almacen.bd.execute('DELETE FROM mensajes WHERE chat = ?', [c.chat]);
    canales.removeWhere((x) => x.id == c.id);
    _pistasK = null;
    _avisar();
  }

  static Uint8List _porFirmar(Uint8List claveCanal, Uint8List claro) =>
      unir([utf8.encode('synchronichat/canal/1'), claveCanal, claro]);

  void _enviarACanal(
    CanalPublico k,
    Tipo tipo,
    Uint8List id,
    Uint8List cuerpo,
    Prioridad prioridad,
    int duracion,
    int horas,
    String? mensajeId,
  ) {
    final saltos = _saltosAlAzar(), minuto = Paquete.minutoDe(_reloj());
    final claro = Contenido(tipo, id, _ahora, cuerpo, duracion: duracion, saltosInicio: saltos).serializar();
    final interior =
        (Escritor()
              ..bytes(yo!.firma.publica)
              ..bytes(yo!.dh.publica)
              ..texto(yo!.alias)
              ..bytes(Sodio.i.firmar(_porFirmar(k.clave, claro), yo!.firma.secreta))
              ..bytes(claro))
            .listo();
    final nonce = Sodio.i.aleatorio(Sodio.largoNonce);
    final p = Paquete(
      tipo: TipoPaquete.canal,
      prioridad: prioridad,
      creadoMin: minuto,
      horas: horas,
      pista: Paquete.pistaDe(k.clave, minuto ~/ 1440),
      acuse: Uint8List(8),
      carga: unir([nonce, Sodio.i.sellar(k.clave, nonce, interior)]),
      saltos: saltos,
    );
    _anotarEnvio(p, mensajeId);
    red.enviarPropio(p);
  }

  void _entregarDeCanal(Paquete p, Medio medio) {
    final pista = aHex(p.pista);
    final k = canales.where((c) => _pistasDe(c.clave, _hoy).contains(pista)).firstOrNull;
    if (k == null || p.carga.length < Sodio.largoNonce + Sodio.largoSello) return;
    if (k.nombre == nombreCanalSos && !opcion('oirSos')) return;
    final interior = Sodio.i.abrir(k.clave, p.carga.sublist(0, Sodio.largoNonce), p.carga.sublist(Sodio.largoNonce));
    if (interior == null) return;
    final l = Lector(interior);
    final firmaPub = l.bytes(32), dhPub = l.bytes(32);
    final alias = limpiarNombre(l.texto()), firma = l.bytes(64), claro = l.resto();
    if (!Sodio.i.firmaValida(firma, _porFirmar(k.clave, claro), firmaPub)) {
      throw const FormatoInvalido('firma de canal inválida');
    }
    final autor = aHex(idDe(firmaPub, dhPub));
    if (autor == miId || contactos[autor]?.estado == EstadoContacto.revocado) return;
    final c = Contenido.leer(claro);
    if (!const {Tipo.texto, Tipo.ubicacion, Tipo.sos, Tipo.aSalvo}.contains(c.tipo)) return;
    if ((c.creado - _ahora).abs() > 9 * 86400) return;
    almacen.ponerAjuste('alias.$autor', Uint8List.fromList(utf8.encode(alias)));
    _guardarRecibido(c, k.chat, autor, p, medio);
  }

  // ---------- Estados de los envíos ----------

  void _alEnRed(String paquete) {
    almacen.bd.execute(
      'UPDATE mensajes SET estado = ? WHERE estado = ? AND id = (SELECT mensaje FROM envios WHERE paquete = ?)',
      [EstadoMensaje.enRed.index, EstadoMensaje.pendiente.index, paquete],
    );
    _avisar();
  }

  void _alEntregado(String paquete, Uint8List huella) {
    final f = almacen.bd.select('SELECT mensaje, acuse FROM envios WHERE paquete = ?', [paquete]);
    if (f.isEmpty || !Sodio.i.iguales(f.first['acuse'] as Uint8List, huella)) return;
    final m = f.first['mensaje'] as String;
    almacen.bd.execute('DELETE FROM envios WHERE paquete = ?', [paquete]);
    final faltan = almacen.bd.select('SELECT COUNT(*) AS n FROM envios WHERE mensaje = ?', [m]).first['n'] as int;
    almacen.bd.execute('UPDATE mensajes SET estado = ? WHERE id = ?', [
      (faltan == 0 ? EstadoMensaje.entregado : EstadoMensaje.enRed).index,
      m,
    ]);
    _avisar();
  }

  // ---------- Emergencia ----------

  bool get sosActivo => almacen.ajuste('sos')?.isNotEmpty ?? false;
  DateTime? _proximoSos;
  int _enviosSos = 0;

  /// Empieza a mandar mi ubicación cifrada a mis contactos de confianza y, si se pide, al canal abierto.
  Future<void> iniciarSos(String texto, {required bool canalAbierto}) async {
    final e = Escritor()
      ..bytes(Sodio.i.aleatorio(8))
      ..u8(canalAbierto ? 1 : 0)
      ..texto(texto.trim().isEmpty ? 'Necesito ayuda' : texto.trim());
    almacen.ponerAjuste('sos', e.listo());
    _enviosSos = 0;
    await _emitirSos(Tipo.sos);
  }

  Future<void> terminarSos() async {
    if (!sosActivo) return;
    await _emitirSos(Tipo.aSalvo);
    almacen.ponerAjuste('sos', Uint8List(0));
    _avisar();
  }

  List<Contacto> get deConfianza {
    final aceptados = contactos.values.where((c) => c.estado == EstadoContacto.aceptado).toList();
    final marcados = aceptados.where((c) => c.confianza).toList();
    return marcados.isEmpty ? aceptados : marcados;
  }

  Future<void> _emitirSos(Tipo tipo) async {
    final l = Lector(almacen.ajuste('sos')!);
    final id = l.bytes(8), abierto = l.u8() == 1, texto = l.texto();
    final gps = await ubicar?.call();
    final u = Ubicacion(
      gps?.latitud ?? 0,
      gps?.longitud ?? 0,
      precision: gps?.precision ?? 32768,
      bateria: red.bateria,
      nota: tipo == Tipo.sos ? 1 : 2,
    );
    final nota = tipo == Tipo.sos ? texto : 'Estoy a salvo';
    final cuerpo = unir([u.comprimir(), comprimirTexto(gps == null ? '$nota (sin GPS)' : nota)]);
    final canal = canales.where((c) => c.nombre == nombreCanalSos).firstOrNull;
    for (final chat in [for (final c in deConfianza) c.chat, if (abierto && canal != null) canal.chat]) {
      // Un id por chat, siempre el mismo durante toda la emergencia: cada envío actualiza al anterior.
      final idChat = Sodio.i.huella([...id, ...utf8.encode(chat)], n: 8);
      _publicar(
        chat,
        tipo,
        cuerpo,
        datos: u.comprimir(),
        texto: nota,
        prioridad: Prioridad.critica,
        id: idChat,
        horas: 24,
      );
    }
    _enviosSos++;
    // Al principio insiste mucho; después espacia los envíos para que la batería dure.
    final minutos = red.bateria < .15 ? 20 : (_enviosSos < 6 ? 2 : 10);
    _proximoSos = _reloj().add(Duration(minutes: minutos));
    red.anotar(tipo == Tipo.sos ? 'SOS emitido' : 'Aviso "a salvo" emitido');
  }

  // ---------- Ubicación en vivo ----------

  final Map<String, (Uint8List, DateTime)> enVivo = {};
  DateTime? _proximoVivo;

  void compartirEnVivo(String chat, Duration cuanto) {
    enVivo[chat] = (Sodio.i.aleatorio(8), _reloj().add(cuanto));
    _proximoVivo = null;
    _avisar();
  }

  void dejarDeCompartir(String chat) {
    enVivo.remove(chat);
    _avisar();
  }

  // ---------- Consultas para la pantalla ----------

  Mensaje? mensaje(String id) {
    final f = almacen.bd.select('SELECT * FROM mensajes WHERE id = ?', [id]);
    return f.isEmpty ? null : Mensaje.deFila(f.first);
  }

  List<Mensaje> mensajes(String chat, {int limite = 300}) => [
    for (final f in almacen.bd.select('SELECT * FROM mensajes WHERE chat = ? ORDER BY orden DESC, rowid DESC LIMIT ?', [
      chat,
      limite,
    ]))
      Mensaje.deFila(f),
  ];

  void marcarLeido(String chat) {
    almacen.bd.execute(
      'UPDATE mensajes SET leido = 1, vence = CASE WHEN duracion > 0 AND vence = 0 THEN ? + duracion ELSE vence END '
      'WHERE chat = ? AND leido = 0',
      [_ahora, chat],
    );
    if (almacen.bd.updatedRows > 0) _avisar();
  }

  void borrarMensaje(Mensaje m) {
    for (final f in almacen.bd.select('SELECT paquete FROM envios WHERE mensaje = ?', [m.id])) {
      almacen.borrarPaquete(f['paquete'] as String);
    }
    almacen.bd.execute('DELETE FROM envios WHERE mensaje = ?', [m.id]);
    almacen.bd.execute('DELETE FROM mensajes WHERE id = ?', [m.id]);
    _avisar();
  }

  String nombreDe(String id) {
    if (id == miId) return 'Tú';
    final c = contactos[id];
    if (c != null) return c.nombre;
    final a = almacen.ajuste('alias.$id');
    // Fuera de mis contactos, el nombre lleva parte de su huella: dos personas pueden usar el mismo alias.
    final corto = id.length >= 6 ? id.substring(0, 6) : id;
    return a == null ? corto : '${utf8.decode(a, allowMalformed: true)} · $corto';
  }

  String tituloDe(String chat) => switch (chat[0]) {
    'g' => grupo(chat.substring(2))?.nombre ?? 'Grupo',
    'k' => '#${canales.where((c) => c.chat == chat).firstOrNull?.nombre ?? 'canal'}',
    _ => nombreDe(chat.substring(2)),
  };

  List<ResumenChat> chats() {
    final ids = [
      for (final c in contactos.values)
        if (c.estado == EstadoContacto.aceptado || c.estado == EstadoContacto.solicitud) c.chat,
      for (final f in almacen.bd.select('SELECT id FROM grupos')) 'g:${f['id']}',
      for (final c in canales) c.chat,
    ];
    final lista = [
      for (final id in ids)
        ResumenChat(
          id,
          tituloDe(id),
          mensajes(id, limite: 1).firstOrNull,
          _sinLeer(id),
          contacto: id.startsWith('c:') ? contactos[id.substring(2)] : null,
        ),
    ];
    int orden(ResumenChat r) => r.ultimo == null ? 0 : segundos(r.ultimo!.creado);
    return lista..sort((a, b) => orden(b).compareTo(orden(a)));
  }

  int _sinLeer(String chat) =>
      almacen.bd.select('SELECT COUNT(*) AS n FROM mensajes WHERE chat = ? AND leido = 0', [chat]).first['n'] as int;

  /// Personas que están al alcance, se muestran visibles y todavía no son mis contactos.
  List<Tarjeta> get cercanos => {
    for (final v in red.vecinos.values)
      if (v.tarjeta != null && contactos[v.tarjeta!.idHex]?.estado != EstadoContacto.aceptado)
        v.tarjeta!.idHex: v.tarjeta!,
  }.values.toList();

  // ---------- Reloj interno ----------

  bool _enTic = false;
  DateTime? _ultimaLimpieza;

  /// Se llama cada 3 segundos: mueve la red, repite el SOS y borra lo vencido.
  Future<void> tic() async {
    if (_enTic || yo == null) return;
    _enTic = true;
    try {
      final ahora = _reloj();
      red.tic();
      if (sosActivo && (_proximoSos == null || !ahora.isBefore(_proximoSos!))) await _emitirSos(Tipo.sos);
      enVivo.removeWhere((_, v) => ahora.isAfter(v.$2));
      if (enVivo.isNotEmpty && (_proximoVivo == null || !ahora.isBefore(_proximoVivo!))) {
        _proximoVivo = ahora.add(const Duration(minutes: 1));
        final u = await ubicar?.call();
        if (u != null) {
          for (final e in enVivo.entries.toList()) {
            enviarUbicacion(e.key, u, id: e.value.$1);
          }
        }
      }
      if (_ultimaLimpieza == null || ahora.difference(_ultimaLimpieza!).inSeconds.abs() >= 30) {
        _ultimaLimpieza = ahora;
        _limpiar();
      }
    } finally {
      _enTic = false;
    }
  }

  void _limpiar() {
    final minuto = Paquete.minutoDe(_reloj());
    almacen.limpiar(minuto, _ahora);
    // Un mensaje cuyo tiempo de viaje se agotó sin acuse se marca como no entregado.
    almacen.bd.execute(
      'UPDATE mensajes SET estado = ? WHERE chat NOT LIKE ? AND id IN (SELECT mensaje FROM envios WHERE vence < ?)',
      [EstadoMensaje.fallido.index, 'k:%', minuto],
    );
    almacen.bd.execute('DELETE FROM envios WHERE vence < ?', [minuto]);
    for (final k in canales) {
      // Conserva los últimos mensajes de cada canal.
      almacen.bd.execute(
        'DELETE FROM mensajes WHERE chat = ? AND orden < '
        '(SELECT orden FROM mensajes WHERE chat = ? ORDER BY orden DESC LIMIT 1 OFFSET ?)',
        [k.chat, k.chat, maxMensajesCanal],
      );
    }
    // Olvida a quien escribió y en una semana no se presentó.
    final semana = _reloj().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    almacen.bd.execute(
      "DELETE FROM mensajes WHERE chat IN (SELECT 'c:' || contacto FROM sesiones WHERE contacto LIKE 'dh%' AND activa < ?)",
      [semana],
    );
    almacen.bd.execute("DELETE FROM sesiones WHERE contacto LIKE 'dh%' AND activa < ?", [semana]);
    // Datos sueltos de mensajes que ya no existen.
    almacen.bd.execute(
      "DELETE FROM ajustes WHERE k LIKE 'alias.%' AND SUBSTR(k, 7) NOT IN (SELECT autor FROM mensajes)",
    );
    almacen.bd.execute("DELETE FROM ajustes WHERE k LIKE 'ficha.%' AND SUBSTR(k, 7) NOT IN (SELECT id FROM mensajes)");
    _preclave();
    _avisar();
  }

  Future<void> cerrar() async {
    await red.cerrar();
    await _cambios.close();
    almacen.cerrar();
  }
}
