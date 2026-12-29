/// El corazón de la red mesh: recibe paquetes, decide si son para mí, si hay que pasarlos y a quién.
///
/// Usa tres estrategias, de la más barata a la más costosa:
///  1. Ruta conocida: si un vecino dice que alcanza al destinatario, se le entrega a él.
///  2. Mula digital (Spray and Wait): si nadie lo alcanza, se reparten unas pocas copias y se espera.
///  3. Inundación: para canales, acuses y emergencias, se pasa a todos.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'almacen.dart';
import 'bytes.dart';
import 'contenido.dart';
import 'enlace.dart';
import 'identidad.dart';
import 'motor_conectividad.dart';
import 'paquete.dart';
import 'sodio.dart';
import 'transporte.dart';

/// Límite de velocidad: un cubo que se vacía al usarse y se rellena con el tiempo.
class Cubo {
  Cubo(this.capacidad, this.porSegundo) : _fichas = capacidad;
  final double capacidad;
  final double porSegundo;
  double _fichas;
  DateTime? _ultima;

  bool tomar(double costo, DateTime ahora) {
    final pasado = _ultima == null ? 0.0 : max(0, ahora.difference(_ultima!).inMilliseconds) / 1000;
    _ultima = ahora;
    _fichas = min(capacidad, _fichas + pasado * porSegundo);
    if (_fichas < costo) return false;
    _fichas -= costo;
    return true;
  }
}

/// Un teléfono al alcance ahora mismo. Puede tener varios enlaces a la vez (Bluetooth y Wi-Fi).
class Vecino {
  Vecino(this.id);
  final String id;
  final List<Enlace> enlaces = [];

  /// Pista de destinatario -> cuántos saltos hay hasta él pasando por este vecino.
  Map<String, int> rutas = {};

  /// Paquetes que ya tiene, para no mandárselos otra vez.
  final Set<String> conoce = {};
  Tarjeta? tarjeta;
  bool retransmite = true;
  int enVuelo = 0;

  final Cubo cuboPaquetes = Cubo(200, 20);
  final Cubo cuboBytes = Cubo(2e6, 200e3);
  final Cubo cuboCriticos = Cubo(20, .1);

  Set<Medio> get medios => {for (final e in enlaces) e.canal.medio};
}

/// Paquete enviado a un vecino que aún no confirma.
class _Espera {
  _Espera(this.vecino, this.enlace, this.desde, this.limite, this.copias, this.tamano);
  final Vecino vecino;
  final Enlace enlace;
  final DateTime desde;
  final DateTime limite;
  final int copias;
  final int tamano;
}

class Enrutador {
  Enrutador({
    required this.almacen,
    required this.reloj,
    required this.pistasMias,
    required this.pistasCanales,
    required this.entregar,
    required this.alEnRed,
    required this.alEntregado,
    required this.alCambiar,
    required this.miTarjetaVisible,
    required this.alVerCercano,
  });

  final Almacen almacen;
  final Reloj reloj;

  /// Pistas con las que me reconocen, de los últimos 8 días.
  final Set<String> Function() pistasMias;
  final Set<String> Function() pistasCanales;

  /// Entrega un paquete a la app. Devuelve el secreto del acuse si se pudo abrir.
  final Uint8List? Function(Paquete p, Medio medio) entregar;
  final void Function(String idPaquete) alEnRed;
  final void Function(String idPaquete, Uint8List huellaAcuse) alEntregado;
  final void Function() alCambiar;
  final Tarjeta? Function() miTarjetaVisible;
  final void Function(Tarjeta) alVerCercano;

  /// Nombre al azar de este arranque: los vecinos no pueden seguirme de un día a otro con él.
  final Uint8List idTemporal = Sodio.i.aleatorio(8);
  final Map<String, Vecino> vecinos = {};
  final Set<Enlace> _enlaces = {};
  final Map<(String, String), _Espera> _esperas = {};
  final Map<String, (DateTime, int)> _emitidos = {};
  final List<String> registro = [];
  final Random _azar = Random.secure();

  Difusion? radio;
  StreamSubscription<Uint8List>? _oyenteRadio;
  final Cubo _cuboRadio = Cubo(60, 2);

  /// Si el usuario acepta ayudar a transportar mensajes de otros.
  bool retransmitir = true;
  double bateria = 1;
  int recibidos = 0, reenviados = 0, descartados = 0;
  bool _anunciar = false;
  DateTime? _ultimoHola, _ultimoReparto;
  Timer? _repartoPronto;

  static const _maxEnVuelo = 96 * 1024;
  static const _maxSaltosRuta = 4;

  void anotar(String texto) {
    final h = reloj().toLocal();
    String dos(int n) => n.toString().padLeft(2, '0');
    registro.add('${dos(h.hour)}:${dos(h.minute)}:${dos(h.second)}  $texto');
    if (registro.length > 200) registro.removeAt(0);
    alCambiar();
  }

  // ---------- Vecinos ----------

  /// Un transporte abrió una conexión nueva.
  void agregarCanal(Canal c) {
    _enlaces.add(Enlace(c, idTemporal, alAbrir: _abierto, alRecibir: _trama, alCerrar: _cerrado));
  }

  void _abierto(Enlace e) {
    final v = vecinos.putIfAbsent(e.idVecino!, () => Vecino(e.idVecino!));
    final repetidos = v.enlaces.where((o) => o.canal.medio == e.canal.medio).toList();
    v.enlaces.add(e);
    // Dos conexiones iguales con el mismo vecino: uno de los dos lados (siempre el mismo) cierra la vieja.
    if (aHex(idTemporal).compareTo(v.id) < 0) {
      for (final r in repetidos) {
        r.cerrar();
      }
    }
    anotar('Vecino ${v.id.substring(0, 6)} conectado por ${e.canal.medio.nombre}');
    e.enviar(Trama.hola, _hola(v));
    // Le digo qué paquetes ya tengo para que no los repita.
    e.enviar(Trama.inventario, unir([for (final g in almacen.buzon()) deHex(g.id)]));
    _anunciar = true;
    repartirPronto();
  }

  void _cerrado(Enlace e) {
    _enlaces.remove(e);
    final v = vecinos[e.idVecino];
    if (v == null || !v.enlaces.remove(e)) return;
    // Lo que iba por este enlace y no se confirmó, se intentará de nuevo.
    _esperas.removeWhere((clave, x) {
      if (x.enlace != e) return false;
      v.conoce.remove(clave.$2);
      v.enVuelo -= x.tamano;
      return true;
    });
    if (v.enlaces.isEmpty) {
      vecinos.remove(v.id);
      _anunciar = true;
      anotar('Vecino ${v.id.substring(0, 6)} se alejó');
    }
    repartirPronto();
  }

  /// Presentación: a quién puedo alcanzar y a cuántos saltos. No incluye nombres, solo pistas del día.
  Uint8List _hola(Vecino para) {
    final rutas = <String, int>{};
    for (final v in vecinos.values) {
      if (v == para) continue;
      v.rutas.forEach((pista, saltos) {
        if (saltos < _maxSaltosRuta && saltos < (rutas[pista] ?? 99)) rutas[pista] = saltos;
      });
    }
    final mias = pistasMias().take(20).toList(), otras = rutas.entries.take(400).toList();
    final e = Escritor()
      ..u8(retransmitir ? 1 : 0)
      ..u8(mias.length);
    for (final p in mias) {
      e.bytes(deHex(p));
    }
    e.u16(otras.length);
    for (final r in otras) {
      e
        ..bytes(deHex(r.key))
        ..u8(r.value);
    }
    return (e..conLargo(miTarjetaVisible()?.bytes ?? const [])).listo();
  }

  void _leerHola(Vecino v, Uint8List datos) {
    final l = Lector(datos);
    v.retransmite = l.u8() & 1 == 1;
    final rutas = {for (var i = l.u8(); i > 0; i--) aHex(l.bytes(8)): 1};
    for (var i = l.u16(); i > 0; i--) {
      final pista = aHex(l.bytes(8)), saltos = l.u8() + 1;
      if (saltos > 1 && saltos <= _maxSaltosRuta) rutas.putIfAbsent(pista, () => saltos);
    }
    final cambio = rutas.length != v.rutas.length || rutas.keys.any((k) => v.rutas[k] != rutas[k]);
    v.rutas = rutas;
    final t = l.conLargo();
    v.tarjeta = t.isEmpty ? null : Tarjeta.leer(t);
    if (v.tarjeta != null) alVerCercano(v.tarjeta!);
    if (cambio) {
      _anunciar = true;
      repartirPronto();
    }
    alCambiar();
  }

  void _trama(Enlace e, Trama t, Uint8List datos) {
    final v = vecinos[e.idVecino];
    if (v == null) return;
    switch (t) {
      case Trama.hola:
        _leerHola(v, datos);
      case Trama.inventario:
        final l = Lector(datos);
        while (l.restantes >= 12 && v.conoce.length < 5000) {
          v.conoce.add(aHex(l.bytes(12)));
        }
      case Trama.recibido:
        final l = Lector(datos);
        _confirmado(v, aHex(l.bytes(12)), aceptado: l.u8() == 1);
      case Trama.paquete:
        final ahora = reloj();
        if (!v.cuboPaquetes.tomar(1, ahora) || !v.cuboBytes.tomar(datos.length.toDouble(), ahora)) {
          descartados++;
          return;
        }
        final p = Paquete.leer(datos);
        v.conoce.add(p.idHex);
        if (p.prioridad == Prioridad.critica && !v.cuboCriticos.tomar(1, ahora)) {
          descartados++;
          return;
        }
        final ok = _recibir(p, v, e.canal.medio);
        e.enviar(Trama.recibido, [...p.id, ok ? 1 : 0]);
      case Trama.adios:
        e.cerrar();
    }
  }

  // ---------- Recibir ----------

  /// Devuelve true si me hago cargo del paquete: porque es para mí o porque lo voy a transportar.
  bool _recibir(Paquete p, Vecino? de, Medio medio) {
    if (!p.vigente(reloj())) {
      descartados++;
      return false;
    }
    if (!almacen.marcarVisto(p.idHex, p.venceMin + 1440)) return almacen.paquete(p.idHex) != null;
    recibidos++;
    final pista = aHex(p.pista);
    switch (p.tipo) {
      case TipoPaquete.directo:
        if (pistasMias().contains(pista)) {
          final secreto = entregar(p, medio);
          if (secreto == null) {
            descartados++;
          } else {
            _mandarAcuse(p, secreto);
          }
          return true;
        }
        final a = almacen.acuse(p.idHex);
        // Ya se entregó por otro camino: no vale la pena seguir cargándolo.
        if (a != null && Sodio.i.iguales(Paquete.huellaAcuse(a), p.acuse)) return true;
      case TipoPaquete.canal:
        if (pistasCanales().contains(pista)) entregar(p, medio);
      case TipoPaquete.acuse:
        if (!_llegoAcuse(p)) return false;
    }
    if (!retransmitir || p.saltos <= 1) return false;
    final sigue = p.con(saltos: p.saltos - 1);
    final guardado = almacen.guardarPaquete(
      p.idHex,
      sigue.serializar(),
      propio: false,
      copias: p.copias,
      prioridad: p.prioridad.index,
      vence: p.venceMin,
      ahora: segundos(reloj()),
      de: de?.id ?? 'radio',
    );
    if (guardado) {
      reenviados++;
      repartirPronto();
    }
    return guardado;
  }

  /// Comprueba el acuse y, si es verdadero, borra la copia del mensaje que ya llegó.
  bool _llegoAcuse(Paquete p) {
    if (p.carga.length != 28) return false;
    final id = aHex(p.carga.sublist(0, 12)), secreto = p.carga.sublist(12);
    final huella = Paquete.huellaAcuse(secreto);
    final g = almacen.paquete(id);
    if (g != null) {
      if (!Sodio.i.iguales(Paquete.leer(g.datos).acuse, huella)) return false;
      almacen.borrarPaquete(id);
    }
    almacen.guardarAcuse(id, secreto, p.venceMin);
    alEntregado(id, huella);
    return true;
  }

  void _mandarAcuse(Paquete p, Uint8List secreto) {
    final a = Paquete.deAcuse(p, secreto, reloj());
    almacen.marcarVisto(a.idHex, a.venceMin + 1440);
    almacen.guardarPaquete(
      a.idHex,
      a.serializar(),
      propio: false,
      copias: 1,
      prioridad: a.prioridad.index,
      vence: a.venceMin,
      ahora: segundos(reloj()),
      de: 'yo',
    );
    repartirPronto();
  }

  // ---------- Enviar ----------

  /// Pone en el buzón un mensaje escrito en este teléfono.
  void enviarPropio(Paquete p) {
    almacen.marcarVisto(p.idHex, p.venceMin + 1440);
    almacen.guardarPaquete(
      p.idHex,
      p.serializar(),
      propio: true,
      copias: p.copias,
      prioridad: p.prioridad.index,
      vence: p.venceMin,
      ahora: segundos(reloj()),
    );
    repartirPronto();
  }

  /// Junta varios avisos seguidos en un solo reparto.
  void repartirPronto() => _repartoPronto ??= Timer(const Duration(milliseconds: 60), () {
    _repartoPronto = null;
    repartir();
  });

  /// Recorre el buzón y busca a quién darle cada paquete.
  void repartir() {
    _ultimoReparto = reloj();
    if (vecinos.isEmpty && !(radio?.activo ?? false)) return;
    for (final g in almacen.buzon()) {
      _repartirUno(g);
    }
  }

  void _repartirUno(Guardado g) {
    final p = Paquete.leer(g.datos);
    final destino = p.tipo == TipoPaquete.directo ? aHex(p.pista) : null;
    final libres = [
      for (final v in vecinos.values)
        if (!v.conoce.contains(g.id) && v.enVuelo < _maxEnVuelo) v,
    ];
    final alcanza = destino != null && vecinos.values.any((v) => v.rutas.containsKey(destino));

    if (destino == null || p.prioridad == Prioridad.critica) {
      for (final v in libres) {
        if (v.retransmite || v.rutas[destino] == 1) _mandar(v, p, p.copias);
      }
    } else if (alcanza) {
      // Si quien lo alcanza ya lo tiene, solo queda esperar su acuse.
      final mejores = libres.where((v) => v.rutas.containsKey(destino)).toList()
        ..sort((a, b) => a.rutas[destino]!.compareTo(b.rutas[destino]!));
      final yaVa = vecinos.values.any((v) => v.rutas.containsKey(destino) && v.conoce.contains(g.id));
      if (mejores.isNotEmpty && !yaVa) _mandar(mejores.first, p, 1);
    } else {
      // Quien escribió el mensaje siempre conserva una copia para dar a quien aparezca.
      var copias = g.propio ? max(2, g.copias) : g.copias;
      for (final v in libres.where((v) => v.retransmite)) {
        if (copias <= 1) break;
        final mitad = copias ~/ 2;
        _mandar(v, p, mitad);
        copias -= mitad;
      }
    }
    _quizasRadio(g, p, alcanza);
  }

  void _mandar(Vecino v, Paquete p, int copias) {
    final datos = p.con(copias: copias).serializar();
    final por = elegirEnlaces(v.enlaces, tamano: datos.length, prioridad: p.prioridad, bateria: bateria);
    if (por.isEmpty) return;
    v.conoce.add(p.idHex);
    v.enVuelo += datos.length;
    for (final e in por) {
      e.enviar(Trama.paquete, datos);
    }
    final ahora = reloj();
    final plazo = Duration(seconds: 20 + v.enVuelo ~/ por.first.canal.medio.velocidad);
    _esperas[(v.id, p.idHex)] = _Espera(v, por.first, ahora, ahora.add(plazo), copias, datos.length);
  }

  void _confirmado(Vecino v, String id, {required bool aceptado}) {
    final x = _esperas.remove((v.id, id));
    if (x == null) return;
    v.enVuelo -= x.tamano;
    x.enlace.anotar(exito: true, segundos: reloj().difference(x.desde).inMilliseconds / 1000);
    if (aceptado) {
      final g = almacen.paquete(id);
      if (g != null && g.copias > x.copias) almacen.ponerCopias(id, g.copias - x.copias);
      alEnRed(id);
    }
    if (v.enVuelo < _maxEnVuelo ~/ 2) repartirPronto();
  }

  // ---------- Radio ----------

  Future<void> ponerRadio(Difusion? r) async {
    await _oyenteRadio?.cancel();
    await radio?.cerrar();
    radio = r;
    _oyenteRadio = r?.paquetes.listen((datos) {
      if (!_cuboRadio.tomar(1, reloj())) return;
      try {
        _recibir(Paquete.leer(datos), null, r.medio);
      } on Exception {
        descartados++;
      }
    });
    anotar(r == null ? 'Radio desconectada' : 'Radio conectada');
    repartirPronto();
  }

  void _quizasRadio(Guardado g, Paquete p, bool hayRuta) {
    final r = radio;
    if (r == null || !r.activo) return;
    if (!convieneRadio(
      tamano: g.datos.length,
      maximo: r.maxPaquete,
      prioridad: p.prioridad,
      hayRutaDirecta: hayRuta,
      bateria: bateria,
    )) {
      return;
    }
    final ahora = reloj();
    final (ultima, veces) = _emitidos[g.id] ?? (DateTime.utc(2000), 0);
    // Cada repetición espera el doble que la anterior, para no saturar la frecuencia.
    final base = p.prioridad == Prioridad.critica ? 60 : 300;
    if (veces >= 8 || ahora.difference(ultima).inSeconds < base * (1 << veces) ~/ 2) return;
    _emitidos[g.id] = (ahora, veces + 1);
    void emitir() {
      if (r.emitir(p.con(copias: 2).serializar()) && g.propio) alEnRed(g.id);
    }

    // Los que repiten esperan un rato al azar, para que dos radios no hablen a la vez.
    g.propio ? emitir() : Timer(Duration(milliseconds: 300 + _azar.nextInt(2500)), emitir);
  }

  // ---------- Mantenimiento ----------

  /// Se llama cada pocos segundos.
  void tic() {
    final ahora = reloj();
    _esperas.removeWhere((clave, x) {
      if (ahora.isBefore(x.limite)) return false;
      x.enlace.anotar(exito: false);
      x.vecino.enVuelo -= x.tamano;
      x.vecino.conoce.remove(clave.$2);
      return true;
    });
    // Los vecinos se presentan cada minuto: si uno calla dos y medio, la conexión está muerta.
    for (final e in _enlaces.where((e) => DateTime.now().difference(e.ultimaSenal).inSeconds > 150).toList()) {
      e.cerrar();
    }
    if (_anunciar || _ultimoHola == null || ahora.difference(_ultimoHola!).inSeconds >= 60) {
      _anunciar = false;
      _ultimoHola = ahora;
      for (final v in vecinos.values.toList()) {
        elegirEnlaces(
          v.enlaces,
          tamano: 200,
          prioridad: Prioridad.normal,
          bateria: bateria,
        ).firstOrNull?.enviar(Trama.hola, _hola(v));
      }
    }
    if (_ultimoReparto == null || ahora.difference(_ultimoReparto!).inSeconds >= 10) repartir();
    if (_emitidos.length > 2000) _emitidos.clear();
  }

  /// Vuelve a presentarse, por ejemplo al cambiar un ajuste.
  void anunciarme() => _anunciar = true;

  Future<void> cerrar() async {
    _repartoPronto?.cancel();
    for (final e in _enlaces.toList()) {
      e
        ..enviar(Trama.adios)
        ..cerrar();
    }
    await _oyenteRadio?.cancel();
    await radio?.cerrar();
  }
}
